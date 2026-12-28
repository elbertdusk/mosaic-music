import { endpoint } from "../_shared/http.ts";
import { worker } from "./handler.ts";

Deno.serve(endpoint(worker));
