import { createHash } from "node:crypto";

export const hash = (value: string) => createHash("sha256").update(value).digest("hex");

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

// Calendar days relative to the diary's date, never elapsed 24-hour periods.
// The largest difference between two days in Gregorian years 1 through 9999.
function optionalDay(value: unknown): { dayOffset?: number } {
  return value === undefined ? {} : { dayOffset: integer(value, -3_652_058, 3_652_058) };
}

// Keep original one-day documents and notification payloads unchanged.
export function dayField(dayOffset?: number) {
  return dayOffset ? { dayOffset } : {};
}

type DatedMinute = { minute: number; dayOffset?: number };
export function chronologicalPhotos(a: DatedMinute, b: DatedMinute) {
  return (a.dayOffset ?? 0) - (b.dayOffset ?? 0) || a.minute - b.minute;
}

export function hourKey(item: DatedMinute | { hour: number; dayOffset?: number }) {
  return (item.dayOffset ?? 0) * 24 + ("hour" in item ? item.hour : Math.floor(item.minute / 60));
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

function placeName(value: unknown) {
  const place = text(value, 80, true);
  requireValid(!/[\n\r\v\f\u0085\u2028\u2029]/u.test(place));
  return place;
}

function optionalPlace(value: unknown) {
  return value === undefined ? {} : { place: placeName(value) };
}

// Up to 200 photos, four per page. An offline scene edit may arrive before
// its uploads, so bound keys by diary capacity, not the current photo count.
const pageKeys = Array.from({ length: 50 }, (_, i) => String(i));
function pagePlaceNames(value: unknown) {
  const result: Record<string, string> = {};
  for (const [key, name] of Object.entries(fields(value, pageKeys))) {
    const place = placeName(name);
    if (place) result[key] = place;
  }
  return result;
}

function timeZone(value: unknown) {
  requireValid(typeof value === "string" && /^[A-Za-z_][-A-Za-z_0-9+/]{0,95}$/.test(value));
  try {
    new Intl.DateTimeFormat("en", { timeZone: value });
    return value;
  } catch { throw new DiaryError(400, "invalid"); }
}

const kinds = ["train", "soda", "shell", "sun", "cherry", "heart", "flower", "camera"];
const avatarPresets = new Set(["avatar-0", "avatar-1", "avatar-2", "avatar-3", ...kinds.map(kind => "sticker-" + kind)]);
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

function orderedPhotos(value: unknown) {
  requireValid(Array.isArray(value) && value.length >= 2 && value.length <= 200);
  const ids = value.map(uuid);
  requireValid(new Set(ids).size === ids.length);
  return ids;
}

function scene(value: unknown) {
  const { hour, dayOffset, title, notes, stickers, photoOrder, pagePlaces } = fields(value,
    ["hour", "dayOffset", "title", "notes", "stickers", "photoOrder", "pagePlaces"]);
  return { hour: integer(hour, 0, 23), ...optionalDay(dayOffset), title: text(title, 60, true),
    notes: items(notes, note), stickers: items(stickers, sticker),
    ...(pagePlaces === undefined ? {} : { pagePlaces: pagePlaceNames(pagePlaces) }),
    ...(photoOrder === undefined ? {} : { photoOrder: orderedPhotos(photoOrder) }) };
}

// The native client recompresses before upload. Bound both compressed size and decoded
// dimensions before a member's device is asked to open another member's image.
function jpeg(value: unknown, maxBytes = 700_000, squareSide?: number) {
  requireValid(typeof value === "string");
  if (value.length > 4 * Math.ceil(maxBytes / 3)) throw new DiaryError(413, "too-large");
  const bytes = Buffer.from(value, "base64");
  if (bytes.length > maxBytes) throw new DiaryError(413, "too-large");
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
      if (squareSide !== undefined) requireValid(width === squareSide && height === squareSide);
      frame = true;
    }
    offset += length;
  }
  throw new DiaryError(400, "invalid");
}

function avatar(value: unknown) {
  if (value === null) return null;
  const { preset, jpeg: data } = fields(value, ["preset", "jpeg"]);
  if (preset !== undefined) {
    requireValid(typeof preset === "string" && avatarPresets.has(preset) && data === undefined);
    return { preset };
  }
  return { jpeg: jpeg(data, 24_000, 160).toString("base64") };
}

function recipients(value: unknown) {
  requireValid(Array.isArray(value) && value.length > 0 && value.length <= 7);
  const friends = value.map(item => {
    const { uid, sourceID } = fields(item, ["uid", "sourceID"]);
    requireValid(typeof uid === "string" && uid.length && uid.length <= 128);
    return { uid, sourceID: uuid(sourceID) };
  });
  requireValid(new Set(friends.map(friend => friend.uid)).size === friends.length);
  return friends;
}

export function command(input: unknown) {
  requireValid(input && typeof input === "object");
  const { action } = input as Fields;
  const read = (...keys: string[]) => fields(input, ["action", ...keys]);
  if (action === "avatar") {
    read();
    return { action } as const;
  }
  if (action === "inbox") {
    read();
    return { action } as const;
  }
  if (action === "activity") {
    read();
    return { action } as const;
  }
  if (action === "setAvatar") return { action, avatar: avatar(read("avatar").avatar) } as const;
  if (action === "avatars") return { action, id: uuid(read("id").id) } as const;
  if (action === "join" || action === "preview") {
    const { token, name } = action === "preview" ? read("token") : read("token", "name");
    requireValid(typeof token === "string" && /^[A-Za-z0-9_-]{43}$/.test(token));
    if (action === "preview") return { action, token } as const;
    return { action, token, name: text(name, 30) } as const;
  }
  const id = uuid((input as Fields).id);
  switch (action) {
    case "create":
    case "updateAlbum": {
      const { name, revision, title, date, dayZone, friends, place } = read("id", "title", "date", "dayZone", "place",
        ...action === "create" ? ["name", "friends"] : ["revision"]);
      const album = { id, title: text(title, 60), date: integer(date, -62_135_596_800, 253_402_300_799),
        dayZone: timeZone(dayZone), ...optionalPlace(place) };
      if (action === "create") return { action, ...album, name: text(name, 30),
        ...(friends === undefined ? {} : { friends: recipients(friends) }) } as const;
      return { action, ...album, revision: integer(revision, 0, Number.MAX_SAFE_INTEGER) } as const;
    }
    case "deleteAlbum":
      return { action, id, revision: integer(read("id", "revision").revision, 0, Number.MAX_SAFE_INTEGER) } as const;
    case "accept":
      return { action, id, name: text(read("id", "name").name, 30) } as const;
    case "decline":
      read("id");
      return { action, id } as const;
    case "pending":
      read("id");
      return { action, id } as const;
    case "inviteFriends":
      return { action, id, friends: recipients(read("id", "friends").friends) } as const;
    case "invite": {
      const { reusable } = read("id", "reusable");
      requireValid(reusable === undefined || reusable === true);
      return { action, id, reusable } as const;
    }
    case "read": {
      const { revision } = read("id", "revision");
      return { action, id, revision: revision === undefined ? undefined : integer(revision, 0, Number.MAX_SAFE_INTEGER) } as const;
    }
    case "image":
    case "remove":
      return { action, id, photoID: uuid(read("id", "photoID").photoID) } as const;
    case "add": {
      const { photoID, minute, dayOffset, jpeg: data, place } = read("id", "photoID", "minute", "dayOffset", "jpeg", "place");
      return { action, id, photoID: uuid(photoID), minute: integer(minute, 0, 1439),
        ...optionalDay(dayOffset), ...optionalPlace(place), jpeg: jpeg(data) } as const;
    }
    case "retime": {
      const { photoID, minute, dayOffset, place } = read("id", "photoID", "minute", "dayOffset", "place");
      return { action, id, photoID: uuid(photoID), minute: integer(minute, 0, 1439),
        ...optionalDay(dayOffset), ...optionalPlace(place) } as const;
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
  id: string; title: string; date: number; dayZone: string; place?: string; owner: string; revision: number;
  members: { uid: string; name: string }[];
  photos: { id: string; minute: number; dayOffset?: number; uid: string; place?: string }[];
  scenes: ReturnType<typeof scene>[];
};

export type StoredAlbum = Snapshot | { deleted: true; ownerHash: string; memberHashes: string[] };

// Build 14 indexes scenes by hour alone. Project only the response, never
// the manifest used by a transaction or returned to a day-aware client.
export function legacySnapshot(book: Snapshot): Snapshot {
  return { ...book, photos: book.photos.filter(photo => !photo.dayOffset),
    scenes: book.scenes.filter(page => !page.dayOffset) };
}

export function requireMember(book: StoredAlbum | undefined, uid: string): asserts book is Snapshot {
  if (book && "deleted" in book) {
    if (book.memberHashes.includes(hash(uid))) throw new DiaryError(410, "album-deleted");
    throw new DiaryError(403, "forbidden");
  }
  if (!book?.members.some(member => member.uid === uid)) throw new DiaryError(403, "forbidden");
}

// Keep a permanent marker so that delayed create requests cannot revive a deleted album.
// Only the original owner can repeat cleanup after a lost response.
export function albumDeletion(book: StoredAlbum | undefined, uid: string, revision: number) {
  if (book && "deleted" in book && book.ownerHash === hash(uid)) return null;
  requireMember(book, uid);
  if (book.owner !== uid) throw new DiaryError(403, "forbidden");
  if (book.revision !== revision) throw new DiaryError(409, "conflict");
  const members = book.members.map(member => member.uid);
  const marker: StoredAlbum = { deleted: true, ownerHash: hash(uid), memberHashes: members.map(hash) };
  return { marker, members };
}

// Older clients omit place. Only an explicitly empty name removes it.
function updatePlace(target: { place?: string }, place?: string) {
  if (place === undefined || place === (target.place ?? "")) return false;
  if (place) target.place = place;
  else delete target.place;
  return true;
}

// The transaction checks membership before calling this, and only increments
// the revision if at least one album field actually changed.
export function updateAlbum(book: Snapshot, uid: string, change: Extract<Command, { action: "updateAlbum" }>) {
  if (book.owner !== uid) throw new DiaryError(403, "forbidden");
  if (book.revision !== change.revision) throw new DiaryError(409, "conflict");
  const placeChanged = updatePlace(book, change.place);
  if (!placeChanged && book.title === change.title && book.date === change.date && book.dayZone === change.dayZone) return false;
  book.title = change.title;
  book.date = change.date;
  book.dayZone = change.dayZone;
  return true;
}

function hasContent(page: Snapshot["scenes"][number]) {
  return Boolean(page.title || page.notes.length || page.stickers.length || page.photoOrder || page.pagePlaces);
}

// A photo leaving its hour must also leave that hour's layout in the same write.
export function prunePhotoOrder(book: Snapshot, photo: Snapshot["photos"][number]) {
  const page = book.scenes.find(item => hourKey(item) === hourKey(photo));
  if (!page?.photoOrder) return;
  page.photoOrder = page.photoOrder.filter(id => id !== photo.id);
  if (page.photoOrder.length < 2) delete page.photoOrder;
  if (!hasContent(page)) book.scenes = book.scenes.filter(item => item !== page);
}

// The transaction checks authorship first. The client updates the hour's
// page names separately when a layout change also moves or removes a page.
export function retimePhoto(book: Snapshot, photo: Snapshot["photos"][number], change: Extract<Command, { action: "retime" }>) {
  const placeChanged = updatePlace(photo, change.place);
  const dayOffset = change.dayOffset ?? photo.dayOffset ?? 0;
  if (photo.minute === change.minute && (photo.dayOffset ?? 0) === dayOffset) return placeChanged;
  if (hourKey(photo) !== hourKey({ minute: change.minute, dayOffset })) prunePhotoOrder(book, photo);
  photo.minute = change.minute;
  if (dayOffset) photo.dayOffset = dayOffset;
  else delete photo.dayOffset;
  return true;
}

// Editing a page is atomic. Peers can decorate it together, but no one can erase,
// claim, reorder or overwrite someone else's note, even by supplying a different UID.
export function editScene(book: Snapshot, uid: string, edit: Extract<Command, { action: "edit" }>) {
  if (book.revision !== edit.revision) throw new DiaryError(409, "conflict");
  const next = { ...edit.scene };
  if (!next.dayOffset) delete next.dayOffset;
  const key = hourKey(next);
  const previous = book.scenes.find(page => hourKey(page) === key);
  // Omitted by legacy clients. An explicit map replaces the entire hour,
  // including an empty map when the last page name is removed.
  if (next.pagePlaces === undefined && previous?.pagePlaces) next.pagePlaces = previous.pagePlaces;
  if (next.pagePlaces && !Object.keys(next.pagePlaces).length) delete next.pagePlaces;
  if (next.photoOrder) {
    const available = new Set(book.photos.filter(photo => hourKey(photo) === key).map(photo => photo.id));
    requireValid(next.photoOrder.every(id => available.has(id)));
  } else if (previous?.photoOrder) {
    // Older clients omit layout data when editing a title, sticker or note.
    next.photoOrder = previous.photoOrder;
  }
  const others = (page?: typeof next) => page?.notes.filter(note => note.uid !== uid) ?? [];
  const before = others(previous);
  const after = others(next);
  if (before.length !== after.length || before.some((note, i) =>
    note.id !== after[i].id || note.uid !== after[i].uid || note.body !== after[i].body ||
    note.page !== after[i].page || note.x !== after[i].x || note.y !== after[i].y)) {
    throw new DiaryError(403, "forbidden");
  }
  const pages = book.scenes.filter(page => page !== previous);
  if (hasContent(next)) pages.push(next);
  book.scenes = pages.sort((a, b) => hourKey(a) - hourKey(b));
}
