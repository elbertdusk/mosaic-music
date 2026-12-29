import { endpoint } from "../_shared/http.ts";
import { playback } from "./handler.ts";

Deno.serve(endpoint(playback));
