import { validateDocument } from "./document.ts";
import { Image, ImageType } from "imagescript";
import { Failure, readBytes, type Runtime, uuid, valid } from "../_shared/http.ts";
import { api, authorize } from "../_shared/supabase.ts";

const maxPixels = 4_000_000;

async function validateImage(bytes: Uint8Array, mime: string) {
  try {
    if ("image/" + ImageType.getType(bytes) !== mime) throw new Error();
    const info = ImageType.info(bytes);
    if (!info || info.frameCount !== 1 || info.width * info.height > maxPixels) throw new Error();
    // Reject data appended after a normal image trailer. Preserve the original
    // image and its metadata when sharing a room file.
    if (mime === "image/jpeg" && !(bytes.at(-2) === 255 && bytes.at(-1) === 217)) throw new Error();
    if (
      mime === "image/png" &&
      ![0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130].every((v, i) => bytes.at(i - 12) === v)
    ) throw new Error();
    if (
      mime === "image/webp" &&
      new DataView(bytes.buffer, bytes.byteOffset, bytes.length).getUint32(4, true) + 8 !==
        bytes.length
    ) throw new Error();

    // Magic bytes do not prove the file decodes. Bound allocations and work on
    // one thread, without embedded color conversion or HDR processing.
    await Image.decode(bytes, { maxPixels, threads: 1, applyColorProfile: false, gainMap: false });
  } catch {
    throw new Failure(415, "invalid_image");
  }
}

export async function upload(rt: Runtime, req: Request) {
  const room = req.headers.get("x-mosaic-room");
  const mime = req.headers.get("content-type");
  valid(uuid(room) && !new URL(req.url).search && !req.headers.has("content-encoding"));
  if (
    !mime ||
    ![
      "image/jpeg",
      "image/png",
      "image/webp",
      "application/pdf",
      "audio/wav",
      "audio/mp4",
      "video/mp4",
      "text/plain",
    ].includes(mime)
  ) {
    throw new Failure(415, "unsupported_type");
  }
  const user = await authorize(rt, req, "upload");
  const bytes = await readBytes(req, 10_000_000);
  if (mime.startsWith("image/")) await validateImage(bytes, mime);
  else validateDocument(bytes, mime);
  const id = await user.rpc("reserve_file", { p_room: room, p_bytes: bytes.length, p_mime: mime });
  if (!uuid(id)) throw new Failure(403, "upload_denied");

  // Use a single insert under a DB-generated path. An interrupted registration
  // leaves a private reservation for the cleanup worker, never a public URL.
  await api(rt).upload(room, id, mime, bytes);
  const registered = await user.rpc("register_file", { p_room: room, p_id: id });
  if (registered !== id) throw new Failure(403, "registration_denied");
  return { file_id: id };
}
