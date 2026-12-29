import { Failure } from "../_shared/http.ts";
import { validateDocument } from "../mosaic-upload/document.ts";

const encode = (s: string) => new TextEncoder().encode(s);
function denied(bytes: Uint8Array, mime: string) {
  try {
    validateDocument(bytes, mime);
  } catch (error) {
    if (error instanceof Failure && error.status === 415) return;
    throw error;
  }
  throw new Error("Unsupported bytes accepted");
}

Deno.test("static PDF subset requires a valid xref offset and denies interactive actions", () => {
  const base =
    "%PDF-1.7\n1 0 obj << /Type /Catalog /Pages 2 0 R >> endobj\n2 0 obj << /Type /Page >> endobj\n";
  const doc = (extra: string) =>
    encode(
      base + extra + "xref\n0 1\n0000000000 65535 f\ntrailer << /Root 1 0 R >>\nstartxref\n" +
        (base.length + extra.length) + "\n%%EOF",
    );
  validateDocument(doc(""), "application/pdf");
  denied(doc("/OpenAction << /J#53 (unsafe) >>"), "application/pdf");
  denied(doc("/#4AavaScript "), "application/pdf");
  denied(doc("").slice(0, -4), "application/pdf");
  denied(encode("hello"), "application/pdf");
});
Deno.test("UTF-8 text and bounded PCM containers reject mismatches", () => {
  validateDocument(encode("A shared note"), "text/plain");
  denied(new Uint8Array([255, 0]), "text/plain");
  denied(encode("Not audio"), "audio/wav");
  const wav = new Uint8Array(46);
  const view = new DataView(wav.buffer);
  wav.set(encode("RIFF"));
  view.setUint32(4, 38, true);
  wav.set(encode("WAVEfmt "), 8);
  view.setUint32(16, 16, true);
  view.setUint16(20, 1, true);
  view.setUint16(22, 1, true);
  view.setUint32(24, 16000, true);
  wav.set(encode("data"), 36);
  view.setUint32(40, 2, true);
  validateDocument(wav, "audio/wav");
  denied(wav.slice(0, -1), "audio/wav");
});
Deno.test("MP4 requires bounded media and matching track types", () => {
  function box(kind: string, payload: Uint8Array) {
    const bytes = new Uint8Array(payload.length + 8);
    new DataView(bytes.buffer).setUint32(0, bytes.length);
    bytes.set(encode(kind), 4);
    bytes.set(payload, 8);
    return bytes;
  }
  const bytes = new Uint8Array([
    ...box("ftyp", encode("isom0000")),
    ...box("moov", box("trak", box("mdia", box("hdlr", encode("00000000vide000000000000"))))),
    ...box("mdat", new Uint8Array(2)),
  ]);
  validateDocument(bytes, "video/mp4");
  denied(bytes, "audio/mp4");
  denied(bytes.slice(0, -1), "video/mp4");
});
