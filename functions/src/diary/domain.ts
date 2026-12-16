export class DiaryError extends Error {
  constructor(readonly status: number, code: string) { super(code); }
}

function requireValid(test: unknown): asserts test {
  if (!test) throw new DiaryError(400, "invalid");
}

type Fields = Record<string, unknown>;
function fields(value: unknown, keys: string[]): Fields {
  requireValid(value && typeof value === "object" && !Array.isArray(value)
    && Object.keys(value).every(key => keys.includes(key)));
  return value as Fields;
}

function integer(value: unknown, min: number, max: number) {
  requireValid(typeof value === "number" && Number.isSafeInteger(value) && min <= value && value <= max);
  return value;
}

function uuid(value: unknown) {
  requireValid(typeof value === "string" && /^[0-9A-F]{8}-(?:[0-9A-F]{4}-){3}[0-9A-F]{12}$/.test(value));
  return value;
}

// Count extended graphemes as Swift does. Also bound byte length for combining sequences.
const graphemes = new Intl.Segmenter(undefined, { granularity: "grapheme" });
function text(value: unknown, limit: number, empty = false) {
  requireValid(typeof value === "string" && Buffer.byteLength(value) <= 512);
  const trimmed = value.trim();
  requireValid((empty || trimmed.length > 0) && [...graphemes.segment(trimmed)].length <= limit);
  return trimmed;
}

function timeZone(value: unknown) {
  requireValid(typeof value === "string" && /^[A-Za-z_][-A-Za-z_0-9+/]{0,95}$/.test(value));
  try {
    new Intl.DateTimeFormat("en", { timeZone: value });
    return value;
  } catch { throw new DiaryError(400, "invalid"); }
}

const kinds = ["train", "soda", "shell", "sun", "cherry", "heart", "flower", "camera"];
function position(x: unknown, y: unknown) {
  requireValid(typeof x === "number" && x >= 0 && x <= 1 && typeof y === "number" && y >= 0 && y <= 1);
  return { x, y };
}

function note(value: unknown) {
  const { id, body, uid, x, y, page } = fields(value, ["id", "body", "uid", "x", "y", "page"]);
  requireValid(typeof uid === "string" && uid.length && uid.length <= 128);
  // Older notes have no placement. Omit missing values so Firestore can still store them.
  return {
    id: uuid(id), body: text(body, 56), uid,
    ...(x === undefined && y === undefined ? {} : position(x, y)),
    ...(page === undefined ? {} : { page: integer(page, 0, 49) }),
  };
}

function sticker(value: unknown) {
  const { id, kind, x, y } = fields(value, ["id", "kind", "x", "y"]);
  requireValid(typeof kind === "string" && kinds.includes(kind));
  return { id: uuid(id), kind, ...position(x, y) };
}

function items<T extends { id: string }>(value: unknown, decode: (item: unknown) => T) {
  requireValid(Array.isArray(value) && value.length <= 32);
  const result = value.map(decode);
  requireValid(new Set(result.map(item => item.id)).size === result.length);
  return result;
}

function scene(value: unknown) {
  const { hour, title, notes, stickers } = fields(value, ["hour", "title", "notes", "stickers"]);
  return { hour: integer(hour, 0, 23), title: text(title, 60, true),
    notes: items(notes, note), stickers: items(stickers, sticker) };
}

// The native client recompresses before upload. Bound both compressed size and decoded
// dimensions before a member's device is asked to open another member's image.
function jpeg(value: unknown) {
  requireValid(typeof value === "string");
  if (value.length > 4 * Math.ceil(700_000 / 3)) throw new DiaryError(413, "too-large");
  const bytes = Buffer.from(value, "base64");
  if (bytes.length > 700_000) throw new DiaryError(413, "too-large");
  requireValid(bytes.length >= 16 && bytes.toString("base64") === value
    && bytes.readUInt16BE(0) === 0xffd8 && bytes.readUInt16BE(bytes.length - 2) === 0xffd9);
  let frame = false;
  let offset = 2;
  while (offset + 4 < bytes.length - 2) {
    requireValid(bytes[offset++] === 0xff);
    while (bytes[offset] === 0xff) offset++;
    requireValid(offset + 3 <= bytes.length - 2);
    const marker = bytes[offset++];
    const length = bytes.readUInt16BE(offset);
    requireValid(length >= 2 && offset + length < bytes.length - 2);
    if (marker === 0xda) {
      requireValid(frame && length >= 8);
      return bytes;
    }
    if (marker >= 0xc0 && marker <= 0xcf && marker !== 0xc4) {
      requireValid(!frame && marker <= 0xc2 && length >= 11);
      const height = bytes.readUInt16BE(offset + 3);
      const width = bytes.readUInt16BE(offset + 5);
      requireValid(height && width);
      if (width > 4096 || height > 4096) throw new DiaryError(413, "too-large");
      frame = true;
    }
    offset += length;
  }
  throw new DiaryError(400, "invalid");
}

export function command(input: unknown) {
  requireValid(input && typeof input === "object");
  const { action } = input as Fields;
  const read = (...keys: string[]) => fields(input, ["action", ...keys]);
  if (action === "join" || action === "preview") {
    const { token, name } = action === "preview" ? read("token") : read("token", "name");
    requireValid(typeof token === "string" && /^[A-Za-z0-9_-]{43}$/.test(token));
    if (action === "preview") return { action, token } as const;
    return { action, token, name: text(name, 30) } as const;
  }
  const id = uuid((input as Fields).id);
  switch (action) {
    case "create": {
      const { name, title, date, dayZone } = read("id", "name", "title", "date", "dayZone");
      return { action, id, name: text(name, 30), title: text(title, 60),
        date: integer(date, -62_135_596_800, 253_402_300_799), dayZone: timeZone(dayZone) } as const;
    }
    case "invite":
      read("id");
      return { action, id } as const;
    case "read": {
      const { revision } = read("id", "revision");
      return { action, id, revision: revision === undefined ? undefined : integer(revision, 0, Number.MAX_SAFE_INTEGER) } as const;
    }
    case "image":
    case "remove":
      return { action, id, photoID: uuid(read("id", "photoID").photoID) } as const;
    case "add": {
      const { photoID, minute, jpeg: data } = read("id", "photoID", "minute", "jpeg");
      return { action, id, photoID: uuid(photoID), minute: integer(minute, 0, 1439), jpeg: jpeg(data) } as const;
    }
    case "retime": {
      const { photoID, minute } = read("id", "photoID", "minute");
      return { action, id, photoID: uuid(photoID), minute: integer(minute, 0, 1439) } as const;
    }
    case "edit": {
      const { revision, scene: value } = read("id", "revision", "scene");
      return { action, id, revision: integer(revision, 0, Number.MAX_SAFE_INTEGER), scene: scene(value) } as const;
    }
    default: throw new DiaryError(400, "invalid");
  }
}

export type Command = ReturnType<typeof command>;
export type Snapshot = {
  id: string; title: string; date: number; dayZone: string; owner: string; revision: number;
  members: { uid: string; name: string }[];
  photos: { id: string; minute: number; uid: string }[];
  scenes: ReturnType<typeof scene>[];
};

export function requireMember(book: Snapshot | undefined, uid: string): asserts book is Snapshot {
  if (!book || !book.members.some(member => member.uid === uid)) throw new DiaryError(403, "forbidden");
}

// Editing a page is atomic. Peers can decorate it together, but no one can erase,
// claim, reorder or overwrite someone else's note, even by supplying a different UID.
export function editScene(book: Snapshot, uid: string, edit: Extract<Command, { action: "edit" }>) {
  if (book.revision !== edit.revision) throw new DiaryError(409, "conflict");
  const next = edit.scene;
  const previous = book.scenes.find(page => page.hour === next.hour);
  const others = (page?: typeof next) => page?.notes.filter(note => note.uid !== uid) ?? [];
  const before = others(previous);
  const after = others(next);
  if (before.length !== after.length || before.some((note, i) =>
    note.id !== after[i].id || note.uid !== after[i].uid || note.body !== after[i].body ||
    note.page !== after[i].page || note.x !== after[i].x || note.y !== after[i].y)) {
    throw new DiaryError(403, "forbidden");
  }
  const pages = book.scenes.filter(page => page.hour !== next.hour);
  if (next.title || next.notes.length || next.stickers.length) pages.push(next);
  book.scenes = pages.sort((a, b) => a.hour - b.hour);
}
