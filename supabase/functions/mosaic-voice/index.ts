import { endpoint } from "../_shared/http.ts";
import { voice } from "./handler.ts";

Deno.serve(endpoint(voice));
