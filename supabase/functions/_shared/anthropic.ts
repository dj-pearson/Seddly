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
 * Sends one request and returns the complete text, or throws `ai_unavailable`.
 * Only `end_turn` counts as an answer: a refusal, a truncated reply and
 * `schema_enforcement_failed` all arrive as HTTP 200.
 */
export async function askClaude(deps: Deps, log: Log, request: ClaudeRequest): Promise<string> {
  const apiKey = requireEnv(deps, "ANTHROPIC_API_KEY");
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
      // claude-sonnet-5-6 rejects sampling parameters and always thinks, so
      // max_tokens has to cover thinking as well as the answer.
      body: JSON.stringify({
        model: "claude-sonnet-5-6",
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
    const reason = `upstream ${response.status} ${type ?? ""} ${response.headers.get("request-id") ?? ""}`;
    throw response.status === 429 || response.status >= 500
      ? new AiUnreachable(reason)
      : new HttpError("ai_unavailable", reason);
  }
  if (!isObject(body)) throw new HttpError("ai_unavailable", "upstream body is not JSON");
  if (body.stop_reason !== "end_turn") throw new HttpError("ai_unavailable", `stop_reason ${body.stop_reason}`);

  // Thinking blocks come first.
  const text = (Array.isArray(body.content) ? body.content : [])
    .filter((block) => isObject(block) && block.type === "text" && typeof block.text === "string")
    .map((block) => (block as { text: string }).text)
    .join("");
  if (!text.trim()) throw new HttpError("ai_unavailable", "empty answer");
  log("info", "ai_completed", { usage: body.usage });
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
