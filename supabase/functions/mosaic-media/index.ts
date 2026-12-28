import { endpoint } from "../_shared/http.ts";
import { media } from "./handler.ts";

Deno.serve(endpoint(media));
