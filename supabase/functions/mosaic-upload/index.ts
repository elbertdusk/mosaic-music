import { rawEndpoint } from "../_shared/http.ts";
import { upload } from "./handler.ts";

Deno.serve(rawEndpoint(upload));
