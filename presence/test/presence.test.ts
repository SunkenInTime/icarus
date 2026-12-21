import { env, runDurableObjectAlarm, SELF } from "cloudflare:test";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { signPass, verifyPass, type PassClaims } from "../src/pass";
import { CLOSE_PASS_EXPIRED, closeSocket } from "../src/room";

const SECRET = "test-secret";
// A fresh room per test, so sockets closing after one test never reach the next.
let roomCount = 0;
let ROOM = "";
beforeEach(() => {
  ROOM = `strat_${++roomCount}`;
});

function claims(overrides: Partial<PassClaims> = {}): PassClaims {
  return {
    room: ROOM,
    uid: "u-ana",
    name: "Ana",
    avatar: null,
    role: "editor",
    exp: Date.now() + 120_000,
    ...overrides,
  };
}

interface Client {
  ws: WebSocket;
  messages: any[];
  closed: Promise<CloseEvent>;
  next(type: string): Promise<any>;
}

const open: WebSocket[] = [];

async function connect(pass: string, room = ROOM): Promise<Client> {
  const response = await SELF.fetch(
    `https://presence.test/v1/rooms/${room}?pass=${encodeURIComponent(pass)}`,
    { headers: { Upgrade: "websocket" } },
  );
  const ws = response.webSocket;
  if (ws == null) throw new Error(`No socket: ${response.status}`);
  ws.accept();
  open.push(ws);
  const messages: any[] = [];
  const waiters: { type: string; resolve: (m: any) => void }[] = [];
  ws.addEventListener("message", (event: MessageEvent) => {
    const message = JSON.parse(event.data as string);
    const i = waiters.findIndex((w) => w.type === message.t);
    if (i >= 0) waiters.splice(i, 1)[0]!.resolve(message);
    else messages.push(message);
  });
  const closed = new Promise<CloseEvent>((resolve) =>
    ws.addEventListener("close", resolve),
  );
  return {
    ws,
    messages,
    closed,
    next(type) {
      const i = messages.findIndex((m) => m.t === type);
      if (i >= 0) return Promise.resolve(messages.splice(i, 1)[0]);
      return new Promise((resolve) => waiters.push({ type, resolve }));
    },
  };
}

function base64Url(text: string): string {
  return btoa(text).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

const sleep = (ms: number) => new Promise((resolve) => setTimeout(resolve, ms));

afterEach(() => {
  for (const ws of open.splice(0)) {
    closeSocket(ws, 1000);
  }
});

describe("closeSocket", () => {
  it.each([WebSocket.READY_STATE_CLOSING, WebSocket.READY_STATE_CLOSED])(
    "skips a socket already shutting down (readyState %i)",
    (readyState) => {
      const close = vi.fn();
      closeSocket({ readyState, close }, 1000);
      expect(close).not.toHaveBeenCalled();
    },
  );

  it("surfaces unexpected close failures", () => {
    const failure = new Error("close failed");
    const ws = {
      readyState: WebSocket.READY_STATE_OPEN,
      close() {
        throw failure;
      },
    };
    expect(() => closeSocket(ws, 1000)).toThrow(failure);
  });
});

describe("client close", () => {
  it("is answered, so the client's close completes", async () => {
    const ana = await connect(await signPass(claims(), SECRET));
    await ana.next("welcome");
    ana.ws.close(1000);
    const closed = await Promise.race([
      ana.closed,
      sleep(2000).then(() => null),
    ]);
    expect(closed?.code).toBe(1000);
  });
});

describe("room pass", () => {
  it("round-trips valid claims", async () => {
    const c = claims();
    expect(await verifyPass(await signPass(c, SECRET), SECRET, Date.now())).toEqual(c);
  });

  it("rejects a wrong secret, a tampered body, a missing MAC, and expiry", async () => {
    const pass = await signPass(claims(), SECRET);
    const [version, body, mac] = pass.split(".");
    const forged = base64Url(JSON.stringify(claims({ role: "owner" })));
    expect(await verifyPass(pass, "other", Date.now())).toBeNull();
    expect(await verifyPass(`${version}.${forged}.${mac}`, SECRET, Date.now())).toBeNull();
    expect(await verifyPass(`${version}.${body}`, SECRET, Date.now())).toBeNull();
    expect(await verifyPass(pass, SECRET, Date.now() + 121_000)).toBeNull();
  });

  it("rejects malformed base64 instead of throwing", async () => {
    expect(await verifyPass("v1.a.a", SECRET, Date.now())).toBeNull();
    expect(await verifyPass("v1.abcde.ab", SECRET, Date.now())).toBeNull();
    const response = await SELF.fetch(`https://presence.test/v1/rooms/${ROOM}?pass=v1.a.a`, {
      headers: { Upgrade: "websocket" },
    });
    expect(response.status).toBe(401);
  });
});

describe("worker", () => {
  it("refuses a pass for another room", async () => {
    const pass = await signPass(claims({ room: "other_room" }), SECRET);
    const response = await SELF.fetch(
      `https://presence.test/v1/rooms/${ROOM}?pass=${pass}`,
      { headers: { Upgrade: "websocket" } },
    );
    expect(response.status).toBe(401);
  });

  it("refuses an expired pass, plain HTTP, and unknown paths", async () => {
    const expired = await signPass(claims({ exp: Date.now() - 1 }), SECRET);
    const url = `https://presence.test/v1/rooms/${ROOM}?pass=${expired}`;
    const upgrade = { headers: { Upgrade: "websocket" } };
    expect((await SELF.fetch(url, upgrade)).status).toBe(401);
    expect((await SELF.fetch(url)).status).toBe(426);
    expect((await SELF.fetch("https://presence.test/")).status).toBe(404);
  });
});

describe("room", () => {
  it("welcomes, announces joins, relays cursors, and announces leaves", async () => {
    const ana = await connect(await signPass(claims(), SECRET));
    expect(await ana.next("welcome")).toMatchObject({ uid: "u-ana", peers: [] });

    const ben = await connect(
      await signPass(claims({ uid: "u-ben", name: "Ben", role: "viewer" }), SECRET),
    );
    const benWelcome = await ben.next("welcome");
    expect(benWelcome.peers.map((p: any) => p.name)).toEqual(["Ana"]);
    expect((await ana.next("join")).peer).toMatchObject({
      sid: benWelcome.self,
      name: "Ben",
      role: "viewer",
      cursor: null,
    });

    ben.ws.send(JSON.stringify({ t: "cursor", page: "p1", x: 400, y: 300 }));
    expect(await ana.next("cursor")).toEqual({
      t: "cursor",
      sid: benWelcome.self,
      page: "p1",
      x: 400,
      y: 300,
    });

    // A newcomer sees where an existing cursor already is.
    const cy = await connect(await signPass(claims({ uid: "u-cy", name: "Cy" }), SECRET));
    const cyWelcome = await cy.next("welcome");
    const benSeenByCy = cyWelcome.peers.find((p: any) => p.name === "Ben");
    expect(benSeenByCy.cursor).toEqual({ page: "p1", x: 400, y: 300 });

    ben.ws.send(JSON.stringify({ t: "hide" }));
    expect(await ana.next("hide")).toEqual({ t: "hide", sid: benWelcome.self });

    ben.ws.close(1000, "bye");
    expect(await ana.next("leave")).toEqual({ t: "leave", sid: benWelcome.self });
    expect(await cy.next("leave")).toEqual({ t: "leave", sid: benWelcome.self });
  });

  it("ignores malformed cursors", async () => {
    const ana = await connect(await signPass(claims(), SECRET));
    await ana.next("welcome");
    const ben = await connect(await signPass(claims({ uid: "u-ben", name: "Ben" }), SECRET));
    await ben.next("welcome");
    await ana.next("join");

    ben.ws.send("not json");
    ben.ws.send(JSON.stringify({ t: "cursor", page: "p1", x: "1", y: 2 }));
    ben.ws.send(JSON.stringify({ t: "cursor", page: "", x: 1, y: 2 }));
    ben.ws.send(JSON.stringify({ t: "cursor", page: "p1", x: 1e9, y: 2 }));
    ben.ws.send(JSON.stringify({ t: "cursor", page: "p1", x: 5, y: 6 }));
    expect(await ana.next("cursor")).toMatchObject({ x: 5, y: 6 });
    expect(ana.messages.filter((m) => m.t === "cursor")).toEqual([]);
  });

  it("renews a pass for the same person and closes on a forged renewal", async () => {
    const ana = await connect(await signPass(claims(), SECRET));
    await ana.next("welcome");
    const exp = Date.now() + 240_000;
    ana.ws.send(JSON.stringify({ t: "renew", pass: await signPass(claims({ exp }), SECRET) }));
    expect(await ana.next("renewed")).toEqual({ t: "renewed", exp });

    const eve = await connect(await signPass(claims({ uid: "u-eve" }), SECRET));
    await eve.next("welcome");
    eve.ws.send(
      JSON.stringify({ t: "renew", pass: await signPass(claims({ uid: "u-ana" }), SECRET) }),
    );
    expect((await eve.closed).code).toBe(CLOSE_PASS_EXPIRED);
  });

  it("ignores renewals faster than one per ten seconds", async () => {
    const ana = await connect(await signPass(claims(), SECRET));
    await ana.next("welcome");
    ana.ws.send(JSON.stringify({ t: "renew", pass: await signPass(claims(), SECRET) }));
    await ana.next("renewed");
    ana.ws.send(JSON.stringify({ t: "renew", pass: "garbage" }));
    await sleep(100);
    expect(ana.messages).toEqual([]);
    ana.ws.send(JSON.stringify({ t: "cursor", page: "p1", x: 1, y: 1 }));
    await sleep(50);
    // Still connected: the garbage renewal was never even checked.
    expect(ana.ws.readyState).toBe(WebSocket.READY_STATE_OPEN);
  });

  it("stops sending to a silent socket once its pass runs out", async () => {
    const ana = await connect(await signPass(claims(), SECRET));
    await ana.next("welcome");
    const ben = await connect(
      await signPass(claims({ uid: "u-ben", name: "Ben", exp: Date.now() + 300 }), SECRET),
    );
    await ben.next("welcome");
    await ana.next("join");
    await sleep(400);

    // No alarm yet; Ana's cursor is the first thing that happens.
    ana.ws.send(JSON.stringify({ t: "cursor", page: "p1", x: 3, y: 4 }));
    expect((await ben.closed).code).toBe(CLOSE_PASS_EXPIRED);
    expect(ben.messages.filter((m) => m.t === "cursor")).toEqual([]);
  });

  it("limits one person to a few sessions", async () => {
    const pass = await signPass(claims(), SECRET);
    for (let i = 0; i < 4; i++) await (await connect(pass)).next("welcome");
    const response = await SELF.fetch(
      `https://presence.test/v1/rooms/${ROOM}?pass=${encodeURIComponent(pass)}`,
      { headers: { Upgrade: "websocket" } },
    );
    expect(response.status).toBe(429);
    const ben = await connect(await signPass(claims({ uid: "u-ben" }), SECRET));
    expect((await ben.next("welcome")).peers).toHaveLength(4);
  });

  it("closes sockets whose pass ran out at the next sweep", async () => {
    const ana = await connect(await signPass(claims(), SECRET));
    await ana.next("welcome");
    const ben = await connect(
      await signPass(claims({ uid: "u-ben", name: "Ben", exp: Date.now() + 300 }), SECRET),
    );
    const benWelcome = await ben.next("welcome");
    await ana.next("join");
    await sleep(400);

    const stub = env.PRESENCE_ROOM.get(env.PRESENCE_ROOM.idFromName(ROOM));
    expect(await runDurableObjectAlarm(stub)).toBe(true);
    expect((await ben.closed).code).toBe(CLOSE_PASS_EXPIRED);
    expect(await ana.next("leave")).toEqual({ t: "leave", sid: benWelcome.self });
  });

  it("keeps rooms apart", async () => {
    const ana = await connect(await signPass(claims(), SECRET));
    await ana.next("welcome");
    const other = await connect(
      await signPass(claims({ room: "other_room", uid: "u-ben" }), SECRET),
      "other_room",
    );
    expect((await other.next("welcome")).peers).toEqual([]);
    other.ws.send(JSON.stringify({ t: "cursor", page: "p1", x: 1, y: 1 }));
    await sleep(100);
    expect(ana.messages).toEqual([]);
  });
});

describe("editing", () => {
  // Longer than the room's 100 ms editing interval.
  const PAST_INTERVAL_MS = 150;

  /** Ana and Ben in one room, with every arrival message already consumed. */
  async function anaAndBen() {
    const ana = await connect(await signPass(claims(), SECRET));
    await ana.next("welcome");
    const ben = await connect(await signPass(claims({ uid: "u-ben", name: "Ben" }), SECRET));
    const benSid = (await ben.next("welcome")).self as string;
    await ana.next("join");
    return { ana, ben, benSid };
  }

  function editing(page: unknown, groups: unknown, items?: unknown): string {
    return JSON.stringify({ t: "editing", page, groups, items });
  }

  it("relays editing to others without echoing it back", async () => {
    const { ana, ben, benSid } = await anaAndBen();
    ben.ws.send(editing("p1", ["g2", "g1", "g2"]));
    expect(await ana.next("editing")).toEqual({
      t: "editing",
      sid: benSid,
      page: "p1",
      groups: ["g1", "g2"],
      items: [],
    });
    await sleep(100);
    expect(ben.messages).toEqual([]);
  });

  it("relays the canvas items being held, with or without groups", async () => {
    const { ana, ben, benSid } = await anaAndBen();
    ben.ws.send(editing("p1", [], ["i2", "i1", "i2"]));
    expect(await ana.next("editing")).toEqual({
      t: "editing",
      sid: benSid,
      page: "p1",
      groups: [],
      items: ["i1", "i2"],
    });
    await sleep(PAST_INTERVAL_MS);

    ben.ws.send(editing("p1", ["g1"], ["i1", "i2"]));
    expect(await ana.next("editing")).toMatchObject({
      groups: ["g1"],
      items: ["i1", "i2"],
    });
    await sleep(PAST_INTERVAL_MS);

    // Only the items changing is a change.
    ben.ws.send(editing("p1", ["g1"], ["i1"]));
    expect(await ana.next("editing")).toMatchObject({
      groups: ["g1"],
      items: ["i1"],
    });
  });

  it("tells a newcomer what everyone is editing", async () => {
    const { ana, ben, benSid } = await anaAndBen();
    ben.ws.send(editing("p1", ["g1"]));
    await ana.next("editing");

    const cy = await connect(await signPass(claims({ uid: "u-cy", name: "Cy" }), SECRET));
    const peers = (await cy.next("welcome")).peers;
    expect(peers.find((p: any) => p.sid === benSid).editing).toEqual({
      page: "p1",
      groups: ["g1"],
      items: [],
    });
    expect(peers.find((p: any) => p.name === "Ana").editing).toBeNull();
    // Peers already in the room hear about Cy, who is editing nothing.
    expect((await ana.next("join")).peer.editing).toBeNull();
  });

  it("broadcasts a clear and forgets it", async () => {
    const { ana, ben, benSid } = await anaAndBen();
    ben.ws.send(editing("p1", ["g1"]));
    await ana.next("editing");
    await sleep(PAST_INTERVAL_MS);

    ben.ws.send(editing("p1", []));
    expect(await ana.next("editing")).toEqual({
      t: "editing",
      sid: benSid,
      page: null,
      groups: [],
      items: [],
    });
    const cy = await connect(await signPass(claims({ uid: "u-cy", name: "Cy" }), SECRET));
    const peers = (await cy.next("welcome")).peers;
    expect(peers.find((p: any) => p.sid === benSid).editing).toBeNull();
  });

  it("ignores malformed editing", async () => {
    const { ana, ben } = await anaAndBen();
    const long = "g".repeat(129);
    const nine = ["1", "2", "3", "4", "5", "6", "7", "8", "9"];
    ben.ws.send(editing("p".repeat(129), ["g1"]));
    ben.ws.send(editing("p1", [long]));
    ben.ws.send(editing("p1", nine));
    ben.ws.send(editing("p1", "g1"));
    ben.ws.send(editing("p1", { 0: "g1" }));
    ben.ws.send(editing("p1", [""]));
    ben.ws.send(editing("p1", ["g1", 2]));
    ben.ws.send(JSON.stringify({ t: "editing", groups: ["g1"] }));
    ben.ws.send(editing("", ["g1"]));
    ben.ws.send(editing(7, ["g1"]));
    ben.ws.send(editing("p1", ["g1"], "i1"));
    ben.ws.send(editing("p1", ["g1"], [""]));
    ben.ws.send(editing("p1", ["g1"], ["i".repeat(129)]));
    ben.ws.send(editing("p1", [], Array.from({ length: 25 }, (_, i) => `i${i}`)));
    // Malformed messages don't start the rate limit, so this one lands.
    ben.ws.send(editing("p1", ["g1", "g1", "g1", "g1", "g1", "g1", "g1", "g1", "g2"]));
    expect(await ana.next("editing")).toMatchObject({ page: "p1", groups: ["g1", "g2"] });
    expect(ana.messages.filter((m) => m.t === "editing")).toEqual([]);
  });

  it("sends at most one editing per 100 ms, and always the last", async () => {
    const { ana, ben } = await anaAndBen();
    ben.ws.send(editing("p1", ["g1"], ["i1"]));
    ben.ws.send(editing("p1", ["g2"]));
    ben.ws.send(editing("p1", ["g1"], []));
    expect(await ana.next("editing")).toMatchObject({ groups: ["g1"], items: ["i1"] });
    await sleep(50);
    // The burst's last waits for the interval; the one before it never goes.
    expect(ana.messages.filter((m) => m.t === "editing")).toEqual([]);
    expect(await ana.next("editing")).toMatchObject({ groups: ["g1"], items: [] });
    await sleep(PAST_INTERVAL_MS);
    expect(ana.messages.filter((m) => m.t === "editing")).toEqual([]);
  });

  it("sends nothing when a burst ends where it started", async () => {
    const { ana, ben } = await anaAndBen();
    ben.ws.send(editing("p1", ["g1"]));
    expect(await ana.next("editing")).toMatchObject({ groups: ["g1"] });
    ben.ws.send(editing("p1", ["g2"]));
    ben.ws.send(editing("p1", ["g1"]));
    await sleep(PAST_INTERVAL_MS);
    expect(ana.messages.filter((m) => m.t === "editing")).toEqual([]);
  });

  it("relays a clear however soon it follows a change", async () => {
    const { ana, ben } = await anaAndBen();
    // Sent 150 ms apart, but the network delivered them together.
    ben.ws.send(editing("p1", ["g1"]));
    ben.ws.send(editing("p1", []));
    expect(await ana.next("editing")).toMatchObject({ groups: ["g1"] });
    expect(await ana.next("editing")).toMatchObject({ page: null, groups: [] });
  });

  it("doesn't rebroadcast an unchanged editing", async () => {
    const { ana, ben } = await anaAndBen();
    ben.ws.send(editing("p1", ["g1", "g2"]));
    await ana.next("editing");
    await sleep(PAST_INTERVAL_MS);
    // The same set in another order is the same editing.
    ben.ws.send(editing("p1", ["g2", "g1"]));
    await sleep(PAST_INTERVAL_MS);
    expect(ana.messages.filter((m) => m.t === "editing")).toEqual([]);

    // Neither is an empty clear while editing nothing.
    ben.ws.send(editing("p1", []));
    expect(await ana.next("editing")).toMatchObject({ page: null, groups: [] });
    await sleep(PAST_INTERVAL_MS);
    ben.ws.send(editing("p2", []));
    await sleep(PAST_INTERVAL_MS);
    expect(ana.messages.filter((m) => m.t === "editing")).toEqual([]);

    // The same groups on another page is a change.
    ben.ws.send(editing("p2", ["g1", "g2"]));
    expect(await ana.next("editing")).toMatchObject({ page: "p2", groups: ["g1", "g2"] });
  });

  it("keeps editing through a renewal and its profile refresh", async () => {
    const { ana, ben, benSid } = await anaAndBen();
    ben.ws.send(editing("p1", ["g1"]));
    await ana.next("editing");

    const pass = await signPass(claims({ uid: "u-ben", name: "Benjamin" }), SECRET);
    ben.ws.send(JSON.stringify({ t: "renew", pass }));
    await ben.next("renewed");
    expect((await ana.next("join")).peer).toMatchObject({
      sid: benSid,
      name: "Benjamin",
      editing: { page: "p1", groups: ["g1"] },
    });

    const cy = await connect(await signPass(claims({ uid: "u-cy", name: "Cy" }), SECRET));
    const peers = (await cy.next("welcome")).peers;
    expect(peers.find((p: any) => p.sid === benSid).editing).toEqual({
      page: "p1",
      groups: ["g1"],
      items: [],
    });
  });
});
