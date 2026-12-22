import { runtimeDeps } from "../_shared/http.ts";
import { createHandler } from "./handler.ts";

Deno.serve(createHandler(runtimeDeps));
