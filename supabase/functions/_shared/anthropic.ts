import { type Deps, HttpError, isObject, type JsonObject, type Log, requireEnv } from "./http.ts";

export interface ClaudeRequest {
  system: string;
  user: string;
  maxTokens: number;
  effort: "low" | "medium";
  schema?: JsonObject;
  timeoutMs: number;
}

/**
 * The model the functions call. Set `ANTHROPIC_MODEL` to change it without a
 * deploy; `supabase/scripts/check-anthropic-model.sh` confirms an id exists.
 */
export const DEFAULT_MODEL = "claude-sonnet-5-6";

export function modelFromEnv(deps: Deps): string {
  return deps.env("ANTHROPIC_MODEL")?.trim() || DEFAULT_MODEL;
}

/**
 * The API never worked on the request, so the caller's quota can be returned.
 * A timeout is not that: the tokens are spent, and refunding them would let
 * anyone who can provoke slow answers run without a limit.
 */
export class AiUnreachable extends HttpError {
  constructor(reason: string) {
    super("ai_unavailable", reason);
  }
}

/**
 * The API refused the request itself (unknown model, bad key, a parameter the
 * model does not take). That is our configuration, not the user's input, and
 * nothing was spent, so it is refunded and stays a 502: queued items succeed
 * once the configuration is fixed.
 */
export class AiMisconfigured extends AiUnreachable {}

/**
 * The model answered, but not with something usable. A 422 that clients do not
 * retry. `refund` is false where the user's own text can provoke the failure
 * (a refusal, a truncated answer), so it cannot be used to run without a limit.
 */
export class ModelOutputInvalid extends HttpError {
  constructor(reason: string, readonly refund: boolean) {
    super("model_output_invalid", reason);
  }
}

/** Whether a failed call gives the user's daily quota back. */
export function refundsQuota(error: unknown): boolean {
  return error instanceof AiUnreachable || (error instanceof ModelOutputInvalid && error.refund);
}

/**
 * Sends one request and returns the complete text. Throws `ai_unavailable`
 * when the API cannot be used and `model_output_invalid` when its answer
 * cannot. Only `end_turn` counts as an answer: a refusal, a truncated reply and
 * `schema_enforcement_failed` all arrive as HTTP 200.
 */
export async function askClaude(deps: Deps, log: Log, request: ClaudeRequest): Promise<string> {
  const apiKey = requireEnv(deps, "ANTHROPIC_API_KEY");
  const model = modelFromEnv(deps);
  let response: Response;
  let body: unknown;
  try {
    response = await deps.fetch("https://api.anthropic.com/v1/messages", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-api-key": apiKey,
        "anthropic-version": "2023-06-01",
      },
      // The current models reject sampling parameters and always think, so
      // max_tokens has to cover thinking as well as the answer.
      body: JSON.stringify({
        model,
        max_tokens: request.maxTokens,
        output_config: {
          effort: request.effort,
          ...(request.schema ? { format: { type: "json_schema", schema: request.schema } } : {}),
        },
        system: request.system,
        messages: [{ role: "user", content: request.user }],
      }),
      signal: AbortSignal.timeout(request.timeoutMs),
    });
    body = await response.json().catch((error) => {
      if (error instanceof SyntaxError) return undefined;
      throw error;
    });
  } catch (error) {
    const reason = `request failed: ${error instanceof Error ? error.name : "unknown"}`;
    // fetch reports a failed connection as a TypeError, and a timeout as a DOMException.
    throw error instanceof TypeError ? new AiUnreachable(reason) : new HttpError("ai_unavailable", reason);
  }

  if (!response.ok) {
    // The message can quote the prompt, which is the user's text. Log the type only.
    const type = isObject(body) && isObject(body.error) ? body.error.type : undefined;
    const requestId = response.headers.get("request-id") ?? "";
    const reason = `upstream ${response.status} ${type ?? ""} ${requestId}`;
    if (response.status === 429 || response.status >= 500) throw new AiUnreachable(reason);
    // 404 not_found_error is an unknown model, 401/403 a bad key, 400 a
    // parameter this model does not accept. Every request fails until fixed.
    log("error", "ai_configuration_error", {
      model,
      upstreamStatus: response.status,
      type,
      upstreamRequestId: requestId,
    });
    throw new AiMisconfigured(`configuration: model ${model}, ${reason}`);
  }
  if (!isObject(body)) throw new HttpError("ai_unavailable", "upstream body is not JSON");
  if (body.stop_reason !== "end_turn") {
    // A refusal or a truncated answer can be provoked by the text; a schema
    // failure or anything else is the model's fault.
    const provoked = body.stop_reason === "refusal" || body.stop_reason === "max_tokens";
    throw new ModelOutputInvalid(`stop_reason ${body.stop_reason}`, !provoked);
  }

  // Thinking blocks come first.
  const text = (Array.isArray(body.content) ? body.content : [])
    .filter((block) => isObject(block) && block.type === "text" && typeof block.text === "string")
    .map((block) => (block as { text: string }).text)
    .join("");
  if (!text.trim()) throw new ModelOutputInvalid("empty answer", true);
  log("info", "ai_completed", { model, usage: body.usage });
  return text;
}

/**
 * Encodes untrusted data for a prompt. As JSON with angle brackets escaped, no
 * input can close the surrounding tag, and nothing the user wrote is lost.
 */
export function promptData(tag: string, value: unknown): string {
  const encoded = JSON.stringify(value).replaceAll("<", "\\u003c").replaceAll(">", "\\u003e");
  return `<${tag}>\n${encoded}\n</${tag}>`;
}
