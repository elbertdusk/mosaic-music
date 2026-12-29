import { Failure } from "../_shared/http.ts";

function assertFormat(ok: boolean): asserts ok {
  if (!ok) throw new Failure(415, "invalid_file");
}

function text(bytes: Uint8Array, offset: number, length: number) {
  return String.fromCharCode(...bytes.subarray(offset, offset + length));
}

// Accept only static, classic-xref documents. Never execute PDF actions,
// decompress arbitrary object streams, or fetch references while inspecting.
function pdf(bytes: Uint8Array) {
  const raw = new TextDecoder("latin1").decode(bytes);
  assertFormat(/^%PDF-(1\.[0-7]|2\.0)[\r\n]/.test(raw));
  const end = /startxref\s+(\d{1,10})\s+%%EOF\s*$/.exec(raw);
  assertFormat(end !== null && raw.slice(Number(end[1]), Number(end[1]) + 4) === "xref");
  const names = raw.replace(/#([0-9a-f]{2})/gi, (_, hex) => String.fromCharCode(parseInt(hex, 16)));
  assertFormat(/\/Type\s*\/Catalog\b/.test(names) && /\/Type\s*\/Page\b/.test(names));
  assertFormat(
    !/\/(?:Encrypt|JS|JavaScript|OpenAction|Launch|AA|EmbeddedFile|RichMedia|AcroForm|URI|ObjStm|XFA|SubmitForm|GoToR|Filespec)\b/i
      .test(names),
  );
}

function wave(bytes: Uint8Array, data: DataView) {
  assertFormat(
    bytes.length > 44 && text(bytes, 0, 4) === "RIFF" && text(bytes, 8, 4) === "WAVE" &&
      data.getUint32(4, true) === bytes.length - 8,
  );
  let hasFormat = false;
  let hasData = false;
  for (let i = 12; i < bytes.length;) {
    assertFormat(i + 8 <= bytes.length);
    const kind = text(bytes, i, 4);
    const size = data.getUint32(i + 4, true);
    assertFormat(i + 8 + size <= bytes.length && size > 0);
    if (kind === "fmt ") {
      assertFormat(size >= 16 && data.getUint16(i + 8, true) === 1);
      const channels = data.getUint16(i + 10, true);
      const rate = data.getUint32(i + 12, true);
      assertFormat(channels >= 1 && channels <= 2 && rate >= 8000 && rate <= 192000);
      hasFormat = true;
    }
    if (kind === "data") hasData = true;
    i += 8 + size + size % 2;
  }
  assertFormat(hasFormat && hasData);
}

// Inspect bounded, non-fragmented ISO BMFF boxes. Never follow media links.
function mp4(bytes: Uint8Array, data: DataView, video: boolean) {
  let count = 0;
  let payload = false;
  const tracks = new Set<string>();
  function inspect(start: number, end: number, depth: number) {
    for (let i = start; i < end;) {
      assertFormat(++count <= 4096 && i + 8 <= end);
      const size = data.getUint32(i);
      const type = text(bytes, i + 4, 4);
      assertFormat(size >= 8 && i + size <= end);
      if (i === 0) {
        assertFormat(
          type === "ftyp" && size >= 16 &&
            ["isom", "iso2", "mp41", "mp42", "M4A ", "avc1"].includes(text(bytes, i + 8, 4)),
        );
      }
      if (depth === 0 && type === "mdat" && size > 8) payload = true;
      if (type === ["moov", "trak", "mdia"][depth]) inspect(i + 8, i + size, depth + 1);
      if (depth === 3 && type === "hdlr" && size >= 32) tracks.add(text(bytes, i + 16, 4));
      i += size;
    }
  }
  inspect(0, bytes.length, 0);
  assertFormat(payload && tracks.has("vide") === video && (video || tracks.has("soun")));
}

export function validateDocument(bytes: Uint8Array, mime: string) {
  const data = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  switch (mime) {
    case "application/pdf":
      return pdf(bytes);
    case "video/mp4":
    case "audio/mp4":
      return mp4(bytes, data, mime === "video/mp4");
    case "audio/wav":
      return wave(bytes, data);
    case "text/plain": {
      assertFormat(bytes.length <= 1_000_000 && !bytes.includes(0));
      try {
        assertFormat(new TextDecoder("utf-8", { fatal: true }).decode(bytes).trim().length > 0);
      } catch {
        throw new Failure(415, "invalid_text");
      }
      return;
    }
    default:
      throw new Failure(415, "unsupported_type");
  }
}
