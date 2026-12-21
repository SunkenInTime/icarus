import { DurableObject } from "cloudflare:workers";
import { verifyPass, type PassClaims, type PassRole } from "./pass";

// One room per strategy. The room is a relay: it remembers who is connected,
// where their cursor last was, and which lineup groups and canvas items they
// are editing, only for as long as they are connected. Nothing here is
// written to storage; a cursor is worth nothing a second after it moves.

export interface Env {
  PRESENCE_ROOM: DurableObjectNamespace<PresenceRoom>;
  PRESENCE_PASS_SECRET: string;
}

export interface Cursor {
  page: string;
  x: number;
  y: number;
}

/**
 * What one session is editing on one page: lineup groups, and the canvas
 * items it holds. Never both empty.
 */
export interface Editing {
  page: string;
  groups: string[];
  items: string[];
}

export interface Peer {
  sid: string;
  uid: string;
  name: string;
  avatar: string | null;
  role: PassRole;
  cursor: Cursor | null;
  editing: Editing | null;
}

/** Everything the room knows about one socket. Survives hibernation. */
interface Attachment extends Peer {
  room: string;
  exp: number;
  lastCursorAt: number;
  lastEditingAt: number;
  lastRenewAt: number;
}

export const MAX_PEERS = 25;
/** A few windows each; one pass can't fill the room. */
export const MAX_SESSIONS_PER_USER = 4;
/** How often the room looks for passes that ran out without a renewal. */
export const SWEEP_INTERVAL_MS = 30_000;
/** Faster than any client sends (20/s); only a misbehaving client hits it. */
const MIN_CURSOR_INTERVAL_MS = 25;
/** Editing follows clicks, not pointer motion; anything faster is ignored. */
const MIN_EDITING_INTERVAL_MS = 100;
/** Clients renew once a minute; anything faster is ignored unverified. */
const MIN_RENEW_INTERVAL_MS = 10_000;
const MAX_MESSAGE_CHARS = 2048;
const MAX_PAGE_ID_CHARS = 128;
const MAX_ID_CHARS = 128;
const MAX_EDITING_GROUPS = 8;
const MAX_EDITING_ITEMS = 24;
/** The map is 1000 units tall and 1778 wide; allow the margin around it. */
const COORDINATE_LIMIT = 10_000;

export const CLOSE_PASS_EXPIRED = 4001;

/** Header the Worker uses to hand verified claims to the room. */
export const CLAIMS_HEADER = "X-Icarus-Presence-Claims";

export class PresenceRoom extends DurableObject<Env> {
  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    // Keepalives are answered without waking the room.
    ctx.setWebSocketAutoResponse(
      new WebSocketRequestResponsePair("ping", "pong"),
    );
  }

  override async fetch(request: Request): Promise<Response> {
    const claims = JSON.parse(
      request.headers.get(CLAIMS_HEADER) ?? "null",
    ) as PassClaims | null;
    if (claims === null) return new Response("Missing claims", { status: 400 });

    const others = this.peers();
    if (others.length >= MAX_PEERS) {
      return new Response("Room is full", { status: 503 });
    }
    if (others.filter((p) => p.uid === claims.uid).length >= MAX_SESSIONS_PER_USER) {
      return new Response("Too many sessions", { status: 429 });
    }

    const pair = new WebSocketPair();
    const [client, server] = [pair[0], pair[1]];
    this.ctx.acceptWebSocket(server);

    const self: Attachment = {
      sid: crypto.randomUUID(),
      uid: claims.uid,
      name: claims.name,
      avatar: claims.avatar,
      role: claims.role,
      cursor: null,
      editing: null,
      room: claims.room,
      exp: claims.exp,
      lastCursorAt: 0,
      lastEditingAt: 0,
      lastRenewAt: 0,
    };
    server.serializeAttachment(self);
    send(server, {
      t: "welcome",
      self: self.sid,
      uid: self.uid,
      peers: others.map(toPeer),
    });
    this.broadcast({ t: "join", peer: toPeer(self) }, server);
    await this.scheduleSweep();
    return new Response(null, { status: 101, webSocket: client });
  }

  override async webSocketMessage(
    ws: WebSocket,
    raw: string | ArrayBuffer,
  ): Promise<void> {
    const self = attachmentOf(ws);
    if (self === null) return;
    if (self.exp <= Date.now()) {
      this.drop(ws, self, CLOSE_PASS_EXPIRED, "Pass expired");
      return;
    }
    if (typeof raw !== "string" || raw.length > MAX_MESSAGE_CHARS) return;
    let message: unknown;
    try {
      message = JSON.parse(raw);
    } catch {
      return;
    }
    if (typeof message !== "object" || message === null) return;
    const m = message as Record<string, unknown>;

    switch (m.t) {
      case "cursor": {
        const cursor = parseCursor(m);
        const now = Date.now();
        if (cursor === null || now - self.lastCursorAt < MIN_CURSOR_INTERVAL_MS) {
          return;
        }
        ws.serializeAttachment({ ...self, cursor, lastCursorAt: now });
        this.broadcast({ t: "cursor", sid: self.sid, ...cursor }, ws);
        return;
      }
      case "hide": {
        if (self.cursor === null) return;
        ws.serializeAttachment({ ...self, cursor: null });
        this.broadcast({ t: "hide", sid: self.sid }, ws);
        return;
      }
      case "editing": {
        const editing = parseEditing(m);
        if (editing === undefined) return;
        // Too soon after the last: hold the latest and send it once the
        // interval is up. Dropped, it would leave a notice or outline on
        // everyone's screen; sent at once, it could flood the room.
        const wait = self.lastEditingAt + MIN_EDITING_INTERVAL_MS - Date.now();
        if (wait > 0 || this.heldEditing.has(ws)) {
          this.holdEditing(ws, editing, wait);
          return;
        }
        this.setEditing(ws, self, editing);
        return;
      }
      case "renew": {
        const now = Date.now();
        if (now - self.lastRenewAt < MIN_RENEW_INTERVAL_MS) return;
        ws.serializeAttachment({ ...self, lastRenewAt: now });
        const claims =
          typeof m.pass === "string"
            ? await verifyPass(m.pass, this.env.PRESENCE_PASS_SECRET, now)
            : null;
        // A renewal is for the same person in the same room. Anything else is
        // a client bug or a forgery; either way the socket is done.
        if (claims === null || claims.uid !== self.uid || claims.room !== self.room) {
          this.drop(ws, self, CLOSE_PASS_EXPIRED, "Invalid renewal");
          return;
        }
        // Verifying awaited: the cursor or what is being edited may have
        // changed meanwhile, or the socket closed. Renew what it holds now,
        // never the state from before the wait.
        const current = attachmentOf(ws);
        if (current === null) return;
        const renewed: Attachment = {
          ...current,
          lastRenewAt: now,
          exp: claims.exp,
          name: claims.name,
          avatar: claims.avatar,
          role: claims.role,
        };
        ws.serializeAttachment(renewed);
        send(ws, { t: "renewed", exp: claims.exp });
        // Name, avatar, or role may have changed since the last pass; a join
        // for a known sid replaces that peer.
        if (
          renewed.name !== current.name ||
          renewed.avatar !== current.avatar ||
          renewed.role !== current.role
        ) {
          this.broadcast({ t: "join", peer: toPeer(renewed) }, ws);
        }
        return;
      }
    }
  }

  override async webSocketClose(ws: WebSocket, code: number): Promise<void> {
    const self = attachmentOf(ws);
    if (self !== null) {
      ws.serializeAttachment(null);
      this.broadcast({ t: "leave", sid: self.sid }, ws);
    }
    // A client's close arrives here as CLOSING, and this close is the reply
    // that completes it. Only a socket the room closed itself is CLOSED.
    if (ws.readyState === WebSocket.READY_STATE_CLOSED) return;
    // 1005 and 1006 are reserved codes that can't be sent back.
    ws.close(code === 1005 || code === 1006 ? 1000 : code, "Closed");
  }

  override async webSocketError(ws: WebSocket): Promise<void> {
    const self = attachmentOf(ws);
    if (self !== null) {
      ws.serializeAttachment(null);
      this.broadcast({ t: "leave", sid: self.sid }, ws);
    }
  }

  /**
   * The latest editing each connection sent within the interval of its last,
   * by connection, sent when the interval is up.
   */
  private readonly heldEditing = new Map<WebSocket, Editing | null>();

  private holdEditing(ws: WebSocket, editing: Editing | null, wait: number) {
    const timerRunning = this.heldEditing.has(ws);
    this.heldEditing.set(ws, editing);
    if (timerRunning) return;
    setTimeout(() => {
      const latest = this.heldEditing.get(ws) ?? null;
      this.heldEditing.delete(ws);
      // A connection that closed meanwhile has no attachment.
      const self = attachmentOf(ws);
      if (self !== null) this.setEditing(ws, self, latest);
    }, wait);
  }

  private setEditing(ws: WebSocket, self: Attachment, editing: Editing | null) {
    if (sameEditing(editing, self.editing)) return;
    ws.serializeAttachment({ ...self, editing, lastEditingAt: Date.now() });
    this.broadcast(
      editing === null
        ? { t: "editing", sid: self.sid, page: null, groups: [], items: [] }
        : { t: "editing", sid: self.sid, ...editing },
      ws,
    );
  }

  /** Closes sockets whose pass ran out; keeps sweeping while anyone is here. */
  override async alarm(): Promise<void> {
    this.dropExpired();
    await this.scheduleSweep();
  }

  /**
   * Wakes the room when the next pass runs out, and at least every
   * SWEEP_INTERVAL_MS, so a silent socket whose access was revoked is closed
   * on time. Nothing to do once the room is empty.
   */
  private async scheduleSweep(): Promise<void> {
    const peers = this.peers();
    if (peers.length === 0) return;
    const now = Date.now();
    const nextExpiry = Math.min(...peers.map((p) => p.exp));
    await this.ctx.storage.setAlarm(
      Math.max(now + 1_000, Math.min(now + SWEEP_INTERVAL_MS, nextExpiry)),
    );
  }

  private dropExpired(): void {
    const now = Date.now();
    for (const ws of this.ctx.getWebSockets()) {
      const self = attachmentOf(ws);
      if (self !== null && self.exp <= now) {
        this.drop(ws, self, CLOSE_PASS_EXPIRED, "Pass expired");
      }
    }
  }

  private peers(): Attachment[] {
    const peers: Attachment[] = [];
    for (const ws of this.ctx.getWebSockets()) {
      const peer = attachmentOf(ws);
      if (peer !== null) peers.push(peer);
    }
    return peers;
  }

  private drop(ws: WebSocket, self: Attachment, code: number, reason: string) {
    // Clear the attachment first so the socket stops counting as a peer even
    // before the runtime finishes closing it.
    ws.serializeAttachment(null);
    try {
      closeSocket(ws, code, reason);
    } finally {
      this.broadcast({ t: "leave", sid: self.sid }, ws);
    }
  }

  /** Sends to everyone else whose pass is still good. */
  private broadcast(message: object, except: WebSocket): void {
    this.dropExpired();
    const text = JSON.stringify(message);
    for (const ws of this.ctx.getWebSockets()) {
      if (ws === except || attachmentOf(ws) === null) continue;
      try {
        ws.send(text);
      } catch {
        // The runtime reports the close separately.
      }
    }
  }
}

export function closeSocket(
  ws: Pick<WebSocket, "readyState" | "close">,
  code: number,
  reason?: string,
): void {
  const { readyState } = ws;
  if (
    readyState === WebSocket.READY_STATE_CLOSING ||
    readyState === WebSocket.READY_STATE_CLOSED
  ) {
    return;
  }
  ws.close(code, reason);
}

function attachmentOf(ws: WebSocket): Attachment | null {
  return (ws.deserializeAttachment() as Attachment | null) ?? null;
}

function toPeer(a: Attachment): Peer {
  return {
    sid: a.sid,
    uid: a.uid,
    name: a.name,
    avatar: a.avatar,
    role: a.role,
    cursor: a.cursor,
    editing: a.editing,
  };
}

function send(ws: WebSocket, message: object): void {
  ws.send(JSON.stringify(message));
}

function parseCursor(m: Record<string, unknown>): Cursor | null {
  const { page, x, y } = m;
  if (
    typeof page !== "string" ||
    page.length === 0 ||
    page.length > MAX_PAGE_ID_CHARS ||
    !isCoordinate(x) ||
    !isCoordinate(y)
  ) {
    return null;
  }
  return { page, x, y };
}

/**
 * The groups and items an `editing` message names, each sorted with
 * duplicates dropped, or null when it names none. Undefined when the message
 * is malformed. Clients from before items were relayed send no `items`.
 */
function parseEditing(m: Record<string, unknown>): Editing | null | undefined {
  const { page, groups } = m;
  const items = m.items ?? [];
  if (
    typeof page !== "string" ||
    page.length === 0 ||
    page.length > MAX_PAGE_ID_CHARS ||
    !isIdList(groups) ||
    !isIdList(items)
  ) {
    return undefined;
  }
  const uniqueGroups = [...new Set(groups)].sort();
  const uniqueItems = [...new Set(items)].sort();
  if (
    uniqueGroups.length > MAX_EDITING_GROUPS ||
    uniqueItems.length > MAX_EDITING_ITEMS
  ) {
    return undefined;
  }
  return uniqueGroups.length === 0 && uniqueItems.length === 0
    ? null
    : { page, groups: uniqueGroups, items: uniqueItems };
}

function isIdList(value: unknown): value is string[] {
  return Array.isArray(value) && value.every(isId);
}

function isId(value: unknown): value is string {
  return (
    typeof value === "string" &&
    value.length > 0 &&
    value.length <= MAX_ID_CHARS
  );
}

function sameEditing(a: Editing | null, b: Editing | null): boolean {
  if (a === null || b === null) return a === b;
  return (
    a.page === b.page &&
    sameIds(a.groups, b.groups) &&
    sameIds(a.items, b.items)
  );
}

function sameIds(a: string[], b: string[]): boolean {
  return a.length === b.length && a.every((id, i) => id === b[i]);
}

function isCoordinate(value: unknown): value is number {
  return (
    typeof value === "number" &&
    Number.isFinite(value) &&
    Math.abs(value) <= COORDINATE_LIMIT
  );
}
