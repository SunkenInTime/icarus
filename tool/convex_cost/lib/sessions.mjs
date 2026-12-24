import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import { ConvexHttpClient } from "convex/browser";
import { makeFunctionReference } from "convex/server";
import { measure, summarize } from "./logs.mjs";
import { batches, elementAdds, freehandPayload, pageSliceStarts, seeded } from "./content.mjs";
import { createStrategy, deadline, Device, ELEMENT_FIELD_LEVEL, hash } from "./scenarios.mjs";

const ISSUER = "https://cost.icarus.test";
const COACH = { subject: "cost-coach", issuer: ISSUER, name: "Coach" };
const TEAMMATE = { subject: "cost-teammate", issuer: ISSUER, name: "Teammate" };

const CONTENT_VERSIONS_BATCH = 100;
const SESSION_EDITS = 50;
const PEER_EDITS = 20;
const ROOM_PASS_RENEWALS_PER_HOUR = 24;
const DRAWING_POINTS = 2000;
const LARGE_DRAWING_POINTS = 250;
const ANSWER_DEADLINE_MS = 60_000;

const fullSnapshotArgs = (strategyPublicId) => ({
  strategyPublicId,
  acceptsTrashedPagesLeftOut: true,
  acceptsPictureIds: true,
  elementFieldLevel: ELEMENT_FIELD_LEVEL,
  includeContentVersion: true,
});

const wholePageArgs = (strategyPublicId, pagePublicId) => ({
  strategyPublicId,
  pagePublicId,
  acceptsPictureIds: true,
  elementFieldLevel: ELEMENT_FIELD_LEVEL,
});

function pageVersion(page) {
  return [
    page.page.revision,
    page.content.revision,
    ...page.elements.map((row) => `${row.publicId}:${row.revision}:${row.deleted}`),
    ...page.lineups.map((row) => `${row.publicId}:${row.revision}:${row.deleted}`),
  ].join("|");
}

class PageWatch {
  constructor(device, strategyPublicId, pagePublicId, named) {
    this.device = device;
    this.strategyPublicId = strategyPublicId;
    this.pagePublicId = pagePublicId;
    this.named = named;
    this.waiters = [];
    this.switching = Promise.resolve();
    this.slicing = false;
    this.stopParts = [];
  }

  static async start(device, strategyPublicId, pagePublicId, named = {}) {
    const watch = new PageWatch(device, strategyPublicId, pagePublicId, named);
    const first = new Promise((resolve) => {
      watch.stopWhole = device.watchEach(
        "page:getSnapshot",
        { ...wholePageArgs(strategyPublicId, pagePublicId), ...named },
        (page) => {
          watch.onWhole(page);
          resolve();
        },
      );
    });
    await deadline(first, ANSWER_DEADLINE_MS, `page:getSnapshot of ${pagePublicId}`);
    return watch;
  }

  onWhole(page) {
    if (this.slicing) return;
    this.elements = page.elements;
    const version = pageVersion(page);
    this.firstVersion ??= version;
    if (version !== this.firstVersion) {
      this.switching = this.watchSlices(page.elements.length);
      this.switching.catch(() => {});
    }
    this.notify();
  }

  async watchSlices(elementCount) {
    const starts = pageSliceStarts(elementCount);
    if (starts.length === 1) return;
    this.slicing = true;
    const parts = new Array(starts.length + 1);
    let answered = 0;
    let allAnswered;
    const ready = new Promise((resolve) => (allAnswered = resolve));
    const take = (index) => (value) => {
      if (parts[index] === undefined) answered++;
      parts[index] = value;
      if (answered < parts.length) return;
      this.elements = parts.slice(1).flatMap((slice) => slice.elements);
      this.notify();
      allAnswered();
    };
    const page = { strategyPublicId: this.strategyPublicId, pagePublicId: this.pagePublicId, ...this.named };
    this.stopParts = [
      this.device.watchEach("page:getFrame", page, take(0)),
      ...starts.map((start, index) =>
        this.device.watchEach(
          "page:getElementSlice",
          { ...page, fromPublicId: start, toPublicId: starts[index + 1], elementFieldLevel: ELEMENT_FIELD_LEVEL },
          take(index + 1),
        ),
      ),
    ];
    await deadline(ready, ANSWER_DEADLINE_MS, `the slices of ${this.pagePublicId}`);
    this.stopWhole();
    this.stopWhole = null;
  }

  notify() {
    this.waiters = this.waiters.filter(({ test, resolve }) => {
      if (!test(this.elements)) return true;
      resolve();
      return false;
    });
  }

  waitFor(test) {
    if (test(this.elements)) return Promise.resolve();
    const seen = new Promise((resolve) => this.waiters.push({ test, resolve }));
    return deadline(seen, ANSWER_DEADLINE_MS, `the edit reaching ${this.pagePublicId}`);
  }

  settle() {
    return this.switching;
  }

  row(elementPublicId) {
    return this.elements.find((row) => row.publicId === elementPublicId);
  }

  stop() {
    this.stopWhole?.();
    this.stopParts.forEach((stop) => stop());
  }
}

class Editor {
  constructor(device, strategy, { desktop }) {
    this.device = device;
    this.strategy = strategy;
    this.desktop = desktop;
    this.unsubscribes = [];
  }

  async open(pagePublicId) {
    const strategyPublicId = this.strategy.publicId;
    const shell = await this.device.query("strategy:getShell", { strategyPublicId });
    const pageId = pagePublicId ?? [...shell.pages].sort((a, b) => a.sortIndex - b.sortIndex)[0].publicId;
    await this.device.query("page:getSnapshot", wholePageArgs(strategyPublicId, pageId));
    this.unsubscribes.push(await this.device.watch("strategy:getShell", { strategyPublicId }));
    this.page = await PageWatch.start(this.device, strategyPublicId, pageId);
    await this.device.mutation("presence:issueRoomPass", { strategyPublicId });
    await this.device.query("pages:listTrashed", { strategyPublicId });
    if (this.desktop) await this.device.query("strategy:getFullSnapshot", fullSnapshotArgs(strategyPublicId));
    return this;
  }

  async switchPage(pagePublicId) {
    this.page.stop();
    await this.device.query("page:getSnapshot", wholePageArgs(this.strategy.publicId, pagePublicId));
    this.page = await PageWatch.start(this.device, this.strategy.publicId, pagePublicId);
  }

  close() {
    this.page?.stop();
    this.unsubscribes.forEach((unsubscribe) => unsubscribe());
  }
}

class StoreEditor {
  constructor(device, strategy, { includeTrashed } = {}) {
    this.device = device;
    this.strategy = strategy;
    this.named = { accountSubject: COACH.subject };
    this.listArgs = includeTrashed ? { includeTrashed } : {};
    this.unsubscribes = [];
  }

  async open(pagePublicId) {
    const strategyPublicId = this.strategy.publicId;
    const pageId = pagePublicId ?? this.strategy.pages[0];
    const list = this.device.watch("strategy:getPageList", { strategyPublicId, ...this.named, ...this.listArgs });
    const page = PageWatch.start(this.device, strategyPublicId, pageId, this.named);
    this.unsubscribes.push(await list);
    this.page = await page;
    await this.device.mutation("presence:issueRoomPass", { strategyPublicId });
    await this.device.query("pages:listTrashed", { strategyPublicId });
    return this;
  }

  async switchPage(pagePublicId) {
    this.page.stop();
    this.page = await PageWatch.start(this.device, this.strategy.publicId, pagePublicId, this.named);
  }

  close() {
    this.page?.stop();
    this.unsubscribes.forEach((unsubscribe) => unsubscribe());
  }
}

const FIVE_PAGES = { pageCount: 5, items: 60 };

const makeFivePages = (world, rng, name) => makeStrategy(world.coach, rng, { name, ...FIVE_PAGES });

const editorOf = (store, world, strategy) =>
  store ? new StoreEditor(world.coach, strategy) : new Editor(world.coach, strategy, { desktop: true });

function fivePageOpen(store) {
  return {
    world: "team",
    async run({ env, world, rng }) {
      const strategy = await makeFivePages(world, rng, store ? "five pages, store" : "five pages");
      await rename(strategy);
      const editor = editorOf(store, world, strategy);
      const result = await metered([world.coach], env, () => editor.open());
      editor.close();
      return result;
    },
  };
}

function fivePageReopen(store) {
  return {
    world: "team",
    async run({ env, world, rng }) {
      const strategy = await makeFivePages(world, rng, store ? "reopened, store" : "reopened");
      await rename(strategy);
      (await editorOf(store, world, strategy).open()).close();
      const again = editorOf(store, world, strategy);
      const result = await metered([world.coach], env, () => again.open());
      again.close();
      return result;
    },
  };
}

function fivePageSwitch(store) {
  return {
    world: "team",
    async run({ env, world, rng }) {
      const strategy = await makeFivePages(world, rng, store ? "switched, store" : "switched");
      await rename(strategy);
      const editor = await editorOf(store, world, strategy).open(strategy.pages[2]);
      const result = await metered([world.coach], env, () => editor.switchPage(strategy.pages[3]));
      editor.close();
      return result;
    },
  };
}

function fivePageEdit(store) {
  return {
    world: "team",
    async run({ env, world, rng }) {
      const strategy = await makeFivePages(world, rng, store ? "edited, store" : "edited");
      const strategyPublicId = strategy.publicId;
      if (store) {
        const list = await world.coach.query("strategy:getPageList", { strategyPublicId });
        strategyLives.set(strategyPublicId, list.header.createdAt);
      }
      const editor = await editorOf(store, world, strategy).open();
      const row = editor.page.elements.find((element) => element.payload.kind === "agent");
      const send = store ? sendFromStoreWithLives : sendLive;
      const clientId = rng.uuid();
      const result = await metered([world.coach], env, async () => {
        const revision = await send(world.coach, strategyPublicId, clientId, liveMove(row, rng), row);
        await editor.page.waitFor((elements) =>
          elements.some((seen) => seen.publicId === row.publicId && seen.revision >= revision),
        );
        await editor.page.settle();
      });
      editor.close();
      return store ? withSenderCounts(result) : result;
    },
  };
}

async function watchMyLibrary(device) {
  return [
    await device.watch("folders:listTree", { scope: "all", includeNewestEditAt: true }),
    await device.watch("strategies:listForFolder", { scope: "owned", includeAgentTypes: true }),
    await device.watch("community:listMine", {}),
  ];
}

async function watchSharedLibrary(device) {
  return [
    await device.watch("folders:listTree", { scope: "all", includeNewestEditAt: true }),
    await device.watch("strategies:listSharedWithMe", { includeAgentTypes: true }),
  ];
}

const MOVED_TOGETHER = {
  drawing: ["listOfPoints", "lineStart", "lineEnd", "start", "end", "boundingBox"],
  text: ["position", "size", "fontSize", "sizeVersion"],
  image: ["position", "scale", "sizeVersion"],
};

const shifted = (point, delta) => ({ dx: point.dx + delta.dx, dy: point.dy + delta.dy });

function movedData(kind, data, delta) {
  const moved = { ...data };
  if (kind === "drawing") {
    for (const key of ["lineStart", "lineEnd", "start", "end"]) {
      if (moved[key]) moved[key] = shifted(moved[key], delta);
    }
    if (moved.listOfPoints) moved.listOfPoints = moved.listOfPoints.map((point) => shifted(point, delta));
    if (moved.boundingBox) {
      moved.boundingBox = { min: shifted(moved.boundingBox.min, delta), max: shifted(moved.boundingBox.max, delta) };
    }
    return { moved, fields: MOVED_TOGETHER.drawing.filter((key) => key in data) };
  }
  moved.position = shifted(moved.position, delta);
  const group =
    kind === "utility" && data.type === "customRectangle"
      ? ["position", "rotation", "customWidth", "customLength"]
      : (MOVED_TOGETHER[kind] ?? ["position"]);
  return { moved, fields: group.filter((key) => key in data) };
}

function liveMove(row, rng) {
  const delta = { dx: (rng.next() - 0.5) * 80, dy: (rng.next() - 0.5) * 80 };
  const { moved, fields } = movedData(row.payload.kind, row.payload.data, delta);
  return {
    opId: rng.uuid(),
    type: "element.patch",
    elementPublicId: row.publicId,
    pagePublicId: row.pagePublicId,
    payload: { ...row.payload, data: moved },
    sortIndex: row.sortIndex,
    expectedElementRevision: row.revision,
    merge: { fields: [...fields].sort() },
  };
}

async function sendLive(device, strategyPublicId, clientId, op) {
  const [result] = await device.applyBatch(strategyPublicId, clientId, [op], { includeWasApplied: true });
  return result.appliedRevision;
}

const STORE_SENDER_WAIT_MS = 180;

const LIVE_FOR_MS = 20000;

const heldTimes = new Map();

function storeForm(clientId, op, row) {
  const held = heldTimes.get(clientId);
  const fresh = held !== undefined && performance.now() - held.at <= LIVE_FOR_MS;
  if (fresh) return { op, liveBasis: held.serverTime };
  const base = op.merge.fields.map((field) =>
    field in row.payload.data ? { field, value: row.payload.data[field] } : { field },
  );
  return { op: { ...op, merge: { ...op.merge, base } }, liveBasis: undefined };
}

async function sendFromStore(device, strategyPublicId, clientId, op, row) {
  await new Promise((resolve) => setTimeout(resolve, STORE_SENDER_WAIT_MS));
  const { op: sent, liveBasis } = storeForm(clientId, op, row);
  const results = await device.applyBatch(strategyPublicId, clientId, [sent], {
    includeWasApplied: true,
    readsAccountMismatch: true,
    sendsLiveBasis: true,
    liveBasis,
  });
  if (results.serverTime !== undefined) {
    heldTimes.set(clientId, { serverTime: results.serverTime, at: performance.now() });
  }
  return results[0].appliedRevision;
}

const strategyLives = new Map();

async function sendFromStoreWithLives(device, strategyPublicId, clientId, op, row) {
  await new Promise((resolve) => setTimeout(resolve, STORE_SENDER_WAIT_MS));
  const { op: sent, liveBasis } = storeForm(clientId, op, row);
  const results = await device.applyBatch(
    strategyPublicId,
    clientId,
    [{ ...sent, expectedLife: row.createdAt }],
    {
      includeWasApplied: true,
      readsAccountMismatch: true,
      sendsLiveBasis: true,
      liveBasis,
      sendsLives: true,
      strategyLife: strategyLives.get(strategyPublicId),
    },
  );
  if (results.serverTime !== undefined) {
    heldTimes.set(clientId, { serverTime: results.serverTime, at: performance.now() });
  }
  return results[0].appliedRevision;
}

const namedPage = (device, strategyPublicId, pagePublicId) =>
  device.query("page:getSnapshot", { ...wholePageArgs(strategyPublicId, pagePublicId), accountSubject: COACH.subject });

const namedPageList = (device, strategyPublicId) =>
  device.query("strategy:getPageList", { strategyPublicId, accountSubject: COACH.subject });

const STORE_BURSTS = 5;

const LIVE_BASIS_EDITS = 10;

function withSenderCounts(result) {
  result.metrics.applyBatchCalls = result.summary.byFunction.get("ops:applyBatch")?.runs ?? 0;
  result.metrics.conflictRetries = result.summary.total.conflictRetries;
  return result;
}

async function makeStrategy(
  device,
  rng,
  { name, folderPublicId, pageCount, items, freehandPoints, itemsOnFirstPageOnly, seedBatch = 40 },
) {
  const strategy = await createStrategy(device, rng, { name, folderPublicId, pageCount });
  const clientId = rng.uuid();
  const pages = itemsOnFirstPageOnly ? strategy.pages.slice(0, 1) : strategy.pages;
  for (const page of pages) {
    for (const batch of batches(elementAdds(page, items, rng, { freehandPoints }), seedBatch)) {
      await device.applyBatch(strategy.publicId, clientId, batch);
    }
  }
  return { ...strategy, name, owner: device };
}

async function makeSketch(device, rng) {
  const strategy = await createStrategy(device, rng, { name: "Sketch", pageCount: 1 });
  const page = strategy.pages[0];
  const adds = elementAdds(page, 59, rng);
  const drawingId = rng.uuid();
  adds.push({
    opId: rng.uuid(),
    type: "element.add",
    elementPublicId: drawingId,
    pagePublicId: page,
    payload: freehandPayload(drawingId, DRAWING_POINTS, rng),
    sortIndex: 59,
  });
  const clientId = rng.uuid();
  for (const batch of batches(adds)) await device.applyBatch(strategy.publicId, clientId, batch);
  return { ...strategy, name: "Sketch", owner: device, drawingId };
}

async function share(owner, guest, rng, targetType, targetPublicId, role) {
  const token = `cost-${rng.uuid()}`;
  await owner.mutation("shares:create", { targetType, targetPublicId, token, role });
  await guest.mutation("shares:redeem", { token });
}

async function rename(strategy) {
  const device = strategy.owner;
  const { header } = await device.query("strategy:getShell", { strategyPublicId: strategy.publicId });
  strategy.flipped = !strategy.flipped;
  await device.mutation("strategies:update", {
    strategyPublicId: strategy.publicId,
    name: `${strategy.name} ${strategy.flipped ? "B" : "A"}`,
    expectedRevision: header.revision,
  });
}

async function freshenLists(world) {
  for (const strategy of world.listed) await rename(strategy);
}

async function inParallel(tasks, width) {
  const results = new Array(tasks.length);
  let next = 0;
  const lane = async () => {
    while (next < tasks.length) {
      const index = next++;
      results[index] = await tasks[index]();
    }
  };
  await Promise.all(Array.from({ length: width }, lane));
  return results;
}

const own = (name) => seeded(hash(name));

export async function seedTeam({ env, rng, projectDir }) {
  const coach = new Device(env, COACH);
  const teammate = new Device(env, TEAMMATE);
  await coach.mutation("users:ensureCurrentUser", {});
  await teammate.mutation("users:ensureCurrentUser", {});

  const folders = [];
  for (let i = 0; i < 5; i++) {
    const parent = rng.uuid();
    await coach.mutation("folders:create", { publicId: parent, name: `Map pool ${i + 1}` });
    folders.push(parent);
    for (let j = 0; j < 3; j++) {
      const child = rng.uuid();
      await coach.mutation("folders:create", { publicId: child, name: `Set ${i + 1}.${j + 1}`, parentFolderPublicId: parent });
      folders.push(child);
    }
  }
  const teamFolder = rng.uuid();
  await teammate.mutation("folders:create", { publicId: teamFolder, name: "Team" });
  const small = (device, name, folderPublicId, pageCount) => () =>
    makeStrategy(device, own(name), { name, folderPublicId, pageCount, items: 8, itemsOnFirstPageOnly: true });
  const [large, typical, session, sketch, ...rest] = await inParallel(
    [
      () =>
        makeStrategy(coach, own("Large"), {
          name: "Large",
          pageCount: 20,
          items: 300,
          freehandPoints: LARGE_DRAWING_POINTS,
        }),
      () => makeStrategy(coach, own("Typical"), { name: "Typical", pageCount: 4, items: 60 }),
      () => makeStrategy(coach, own("Session"), { name: "Session", pageCount: 4, items: 60 }),
      () => makeSketch(coach, own("Sketch")),
      ...Array.from({ length: 150 }, (_, i) =>
        small(coach, `Play ${i + 1}`, i < 30 ? undefined : folders[(i - 30) % folders.length], 1 + (i % 4)),
      ),
      ...Array.from({ length: 10 }, (_, i) => small(teammate, `Mine ${i + 1}`, undefined, 2)),
      ...Array.from({ length: 5 }, (_, i) => small(teammate, `Team ${i + 1}`, teamFolder, 2)),
    ],
    8,
  );
  const library = rest.slice(0, 150);
  const teammateOwn = rest.slice(150, 160);
  const inTeamFolder = rest.slice(160);
  await share(teammate, coach, rng, "folder", teamFolder, "viewer");
  for (const strategy of teammateOwn.slice(0, 3)) await share(teammate, coach, rng, "strategy", strategy.publicId, "editor");
  await share(coach, teammate, rng, "strategy", session.publicId, "editor");

  const seededAt = Date.now();
  return {
    settle: () => foldSeedChanges(env, projectDir, seededAt),
    coach,
    teammate,
    typical,
    session,
    large,
    sketch,
    listed: [library[0], library[40], teammateOwn[0], inTeamFolder[0]],
    openable: [...library, large, typical, session, sketch, ...teammateOwn.slice(0, 3), ...inTeamFolder].map(
      (strategy) => strategy.publicId,
    ),
    opened: [typical, session, large, sketch],
  };
}

const rerunsSent = (devices) => devices.reduce((sum, device) => sum + device.wire.answersAfterTheFirst, 0);
const FIRST_ANSWER_WAIT_MS = 5_000;

async function wireCounterUnread(devices) {
  const waitUntil = Date.now() + FIRST_ANSWER_WAIT_MS;
  while (devices.some((device) => device.wire.queriesAwaitingAnAnswer() > 0) && Date.now() < waitUntil) {
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
  return devices.flatMap((device) => {
    const misread = device.wire.misreadFor(device.asked);
    return misread === null
      ? []
      : [`${misread} on ${device.user.name}'s websocket, so query re-runs cannot be trusted: Convex's messages may have changed (lib/wire.mjs)`];
  });
}

async function metered(devices, env, work) {
  const everyDevice = env.devices ?? devices;
  const asked = devices.reduce((sum, device) => sum + device.asked, 0);
  const sent = devices.reduce((sum, device) => sum + device.sentBytes, 0);
  const sentBefore = rerunsSent(everyDevice);
  const measured = await measure(env.logs, env.http, work);
  const queryReruns = rerunsSent(everyDevice) - sentBefore;
  const summary = summarize(measured.entries);
  return {
    summary,
    value: measured.value,
    problems: await wireCounterUnread(everyDevice),
    backendQueryReruns: summary.total.queryRuns - (devices.reduce((sum, device) => sum + device.asked, 0) - asked),
    metrics: {
      functionCalls: summary.total.runs + summary.total.cachedRuns,
      readBytes: summary.total.readBytes,
      writeBytes: summary.total.writeBytes,
      sentBytes: devices.reduce((sum, device) => sum + device.sentBytes, 0) - sent,
      returnBytes: summary.total.returnBytes,
      queryReruns,
    },
  };
}

async function walkLibrary(device) {
  const inventory = await device.query("strategies:listInventory", {});
  const shared = await device.query("strategies:listSharedWithMe", { includeAgentTypes: true });
  const sharedFolders = await device.query("folders:listTree", { scope: "shared", includeNewestEditAt: true });
  const ids = new Set([...inventory.strategies.map((row) => row.publicId), ...shared.map((row) => row.publicId)]);
  for (const folder of sharedFolders) {
    const inFolder = await device.query("strategies:listForFolder", {
      folderPublicId: folder.publicId,
      scope: "shared",
      includeAgentTypes: true,
    });
    for (const row of inFolder) ids.add(row.publicId);
  }
  return [...ids].sort();
}

const versionKey = (answer) =>
  answer.status === "found" ? JSON.stringify([canonical(answer.header), answer.contentVersion]) : null;

function canonical(value) {
  if (Array.isArray(value)) return value.map(canonical);
  if (value === null || typeof value !== "object") return value;
  return Object.fromEntries(Object.keys(value).sort().map((key) => [key, canonical(value[key])]));
}

async function copiedVersions(device, ids) {
  const copied = new Map();
  for (const id of ids) {
    const [answer] = await device.query("strategy:listContentVersions", { strategyPublicIds: [id] });
    copied.set(id, versionKey(answer));
  }
  return copied;
}

async function changedSinceCopied(device, ids, copied) {
  const changed = [];
  for (let start = 0; start < ids.length; start += CONTENT_VERSIONS_BATCH) {
    const answers = await device.query("strategy:listContentVersions", {
      strategyPublicIds: ids.slice(start, start + CONTENT_VERSIONS_BATCH),
    });
    for (const answer of answers) {
      if (versionKey(answer) !== copied.get(answer.strategyPublicId)) changed.push(answer.strategyPublicId);
    }
  }
  return changed;
}

function openScenario(key, title, about) {
  return {
    title,
    about,
    world: "team",
    async run({ env, world }) {
      const strategy = world[key];
      await rename(strategy);
      const editor = new Editor(world.coach, strategy, { desktop: true });
      const result = await metered([world.coach], env, () => editor.open());
      editor.close();
      const fullRead = result.summary.byFunction.get("strategy:getFullSnapshot");
      result.notes = [
        `strategy:getFullSnapshot took ${Math.round((fullRead?.slowestSeconds ?? 0) * 1000)} ms, ` +
          `${Math.round((fullRead?.slowestCodeSeconds ?? 0) * 1000)} ms of it in its own code, where Convex stops a query at 1 s ` +
          "(not budgeted: run time follows the machine)",
      ];
      return result;
    },
  };
}

function pageListScenario(key, title, about) {
  return {
    title,
    about,
    world: "team",
    async run({ env, world }) {
      const strategy = world[key];
      const args = { strategyPublicId: strategy.publicId };
      await rename(strategy);
      const shell = await metered([world.coach], env, () => world.coach.query("strategy:getShell", args));
      await rename(strategy);
      const result = await metered([world.coach], env, () => world.coach.query("strategy:getPageList", args));
      result.notes = [
        `strategy:getShell on the same strategy read ${shell.metrics.readBytes} B and returned ` +
          `${shell.metrics.returnBytes} B in ${shell.metrics.functionCalls} call (not budgeted here)`,
      ];
      return result;
    },
  };
}

async function trashPages(device, strategyPublicId, pagePublicIds, rng) {
  const clientId = rng.uuid();
  for (const pagePublicId of pagePublicIds) {
    const { header } = await device.query("strategy:getShell", { strategyPublicId });
    await device.applyBatch(strategyPublicId, clientId, [
      { opId: rng.uuid(), type: "page.delete", pagePublicId, expectedStrategyRevision: header.revision },
    ]);
  }
}

const TRASH_LIST_LIVE_PAGES = 4;

function trashedPageListScenario(trashed) {
  return {
    title: `Read a page list with ${trashed} pages in the trash`,
    about:
      `One strategy:getPageList with includeTrashed, the account named, of a strategy of ${TRASH_LIST_LIVE_PAGES} ` +
      `live pages and ${trashed} in the trash, all deleted by the reader, after it changed. The note gives the same ` +
      "read without includeTrashed, which every shipped client makes and which reads no page in the trash.",
    world: "team",
    async run({ env, world, rng }) {
      const coach = world.coach;
      const strategy = await makeStrategy(coach, rng, {
        name: `trash list ${trashed}`,
        pageCount: TRASH_LIST_LIVE_PAGES + trashed,
        items: 8,
        itemsOnFirstPageOnly: true,
      });
      await trashPages(coach, strategy.publicId, strategy.pages.slice(TRASH_LIST_LIVE_PAGES), rng);
      const args = { strategyPublicId: strategy.publicId, accountSubject: COACH.subject };
      await rename(strategy);
      const without = await metered([coach], env, () => coach.query("strategy:getPageList", args));
      await rename(strategy);
      const result = await metered([coach], env, () =>
        coach.query("strategy:getPageList", { ...args, includeTrashed: true }),
      );
      result.notes = [
        `without includeTrashed the same read read ${without.metrics.readBytes} B and returned ` +
          `${without.metrics.returnBytes} B (not budgeted here)`,
      ];
      return result;
    },
  };
}

const TRASH_LIST_EDITS = {
  Move: {
    what: "an agent on the first page moved (element.patch), sent as the store's sender sends it",
    async send({ coach, strategy, editor, clientId, rng }) {
      const row = editor.page.elements.find((element) => element.payload.kind === "agent");
      const revision = await sendFromStoreWithLives(coach, strategy.publicId, clientId, liveMove(row, rng), row);
      await editor.page.waitFor((elements) =>
        elements.some((seen) => seen.publicId === row.publicId && seen.revision >= revision),
      );
    },
  },
  Settings: {
    what: "the first page's settings changed (pageContent.patch)",
    op: ({ pagePublicId, page, rng }) => ({
      opId: rng.uuid(),
      type: "pageContent.patch",
      pagePublicId,
      settings: { agentSize: 2, abilitySize: 1, useNeutralTeamColors: false },
      expectedPageContentRevision: page.content.revision,
      expectedLife: page.content.createdAt,
    }),
  },
  Rename: {
    what: "the first page renamed (page.patch)",
    op: ({ pagePublicId, page, rng }) => ({
      opId: rng.uuid(),
      type: "page.patch",
      pagePublicId,
      payload: { name: "Retake", isAutoNamed: false },
      expectedPageRevision: page.page.revision,
      expectedLife: page.page.createdAt,
    }),
  },
};

function trashedListEditScenario(kind, trashed) {
  const edit = TRASH_LIST_EDITS[kind];
  return {
    title: `One edit under a page list with ${trashed} pages in the trash: ${kind.toLowerCase()}`,
    about:
      `The store's editor open on a strategy of ${TRASH_LIST_LIVE_PAGES} live pages (60 items on the first) and ` +
      `${trashed} in the trash, the page list watched with includeTrashed and the account named, then ${edit.what}. ` +
      "Page list re-runs and the bytes they read are what the trash costs a live list on each edit.",
    world: "team",
    async run({ env, world, rng }) {
      const coach = world.coach;
      const strategy = await makeStrategy(coach, rng, {
        name: `trash list ${kind} ${trashed}`,
        pageCount: TRASH_LIST_LIVE_PAGES + trashed,
        items: 60,
        itemsOnFirstPageOnly: true,
      });
      await trashPages(coach, strategy.publicId, strategy.pages.slice(TRASH_LIST_LIVE_PAGES), rng);
      const strategyPublicId = strategy.publicId;
      strategyLives.set(strategyPublicId, (await namedPageList(coach, strategyPublicId)).header.createdAt);
      const page = await namedPage(coach, strategyPublicId, strategy.pages[0]);
      const editor = await new StoreEditor(coach, strategy, { includeTrashed: true }).open();
      const clientId = rng.uuid();
      const result = await metered([coach], env, async () => {
        if (edit.send) await edit.send({ coach, strategy, editor, clientId, rng });
        else {
          await coach.applyBatch(strategyPublicId, clientId, [edit.op({ pagePublicId: strategy.pages[0], page, rng })], {
            includeWasApplied: true,
            readsAccountMismatch: true,
            sendsLives: true,
            strategyLife: strategyLives.get(strategyPublicId),
          });
        }
        await editor.page.settle();
      });
      editor.close();
      const listRow = [...result.summary.byFunction.entries()].find(([name]) => name.includes("getPageList"))?.[1];
      return {
        ...result,
        metrics: {
          ...result.metrics,
          pageListReruns: listRow?.runs ?? 0,
          pageListReadBytes: listRow?.readBytes ?? 0,
        },
      };
    },
  };
}

const trashedListEditScenarios = () =>
  Object.fromEntries(
    Object.keys(TRASH_LIST_EDITS).flatMap((kind) =>
      [0, 5, 50].map((trashed) => [`trashList${kind}${trashed}`, trashedListEditScenario(kind, trashed)]),
    ),
  );

function reopenScenario(desktop) {
  return {
    world: "team",
    async run({ env, world }) {
      await rename(world.typical);
      const first = await new Editor(world.coach, world.typical, { desktop }).open();
      first.close();
      const again = new Editor(world.coach, world.typical, { desktop });
      const result = await metered([world.coach], env, () => again.open());
      again.close();
      return result;
    },
  };
}

function launchScenario({ changed, rereadAll }) {
  return {
    world: "team",
    async run({ env, world, rng }) {
      await freshenLists(world);
      for (const strategy of world.opened) await rename(strategy);
      const copied = await copiedVersions(world.coach, world.openable);
      if (changed) {
        const editor = await new Editor(world.coach, world.typical, { desktop: false }).open();
        const row = editor.page.elements.find((element) => element.payload.kind === "agent");
        await sendLive(world.coach, world.typical.publicId, rng.uuid(), liveMove(row, rng));
        await editor.page.settle();
        editor.close();
      }
      const result = await metered([world.coach], env, async () => {
        const ids = await walkLibrary(world.coach);
        const reread = rereadAll ? ids : await changedSinceCopied(world.coach, ids, copied);
        for (const id of reread) await world.coach.query("strategy:getFullSnapshot", fullSnapshotArgs(id));
        return { walked: ids.length, reread: reread.length };
      });
      result.notes = [`${result.value.walked} strategies in the walk, ${result.value.reread} read whole`];
      return result;
    },
  };
}

function cronJobs(projectDir) {
  const convexDir = join(projectDir, "convex");
  const refs = new Map();
  for (const file of readdirSync(convexDir).filter((name) => name.endsWith(".ts"))) {
    const source = readFileSync(join(convexDir, file), "utf8");
    for (const match of source.matchAll(/export const (\w+) =\s*makeFunctionReference<"(\w+)">\(\s*"([^"]+)"/g)) {
      refs.set(match[1], { kind: match[2], name: match[3] });
    }
  }
  const crons = readFileSync(join(convexDir, "crons.ts"), "utf8");
  const jobs = [];
  for (const match of crons.matchAll(/crons\.interval\(\s*"([^"]+)",\s*\{\s*(minutes|hours):\s*(\d+)\s*\},\s*(\w+),/g)) {
    const ref = refs.get(match[4]);
    if (!ref) throw new Error(`No function reference ${match[4]} for cron ${match[1]}`);
    const minutes = Number(match[3]) * (match[2] === "hours" ? 60 : 1);
    jobs.push({ job: match[1], ...ref, perHour: 60 / minutes });
  }
  if (jobs.length === 0) throw new Error("No crons.interval jobs found in convex/crons.ts");
  return jobs;
}

async function runJob(admin, job) {
  const reference = makeFunctionReference(job.name);
  return job.kind === "action" ? admin.action(reference, {}) : admin.mutation(reference, {});
}

function foldAfterMs(projectDir) {
  const source = readFileSync(join(projectDir, "convex", "lib", "contentVersions.ts"), "utf8");
  const match = source.match(/FOLD_AFTER_MS\s*=\s*([0-9_*\s]+);/);
  if (!match) throw new Error("No FOLD_AFTER_MS in convex/lib/contentVersions.ts");
  return match[1].split("*").reduce((product, factor) => product * Number(factor.replaceAll("_", "").trim()), 1);
}

function requireOwnBackend(env, what) {
  if (!env.ownBackend) throw new Error(`${what} runs maintenance jobs, so it only runs on a backend this run started`);
}

async function foldSeedChanges(env, projectDir, seededAt) {
  requireOwnBackend(env, "Folding the seed's content changes");
  const wait = seededAt + foldAfterMs(projectDir) + 1000 - Date.now();
  if (wait > 0) await new Promise((resolve) => setTimeout(resolve, wait));
  const admin = new ConvexHttpClient(env.url, { skipConvexDeploymentUrlCheck: true });
  admin.setAdminAuth(env.adminKey);
  await idleRun(env, admin, { job: "fold-content-changes", name: "maintenance:foldContentChanges", kind: "mutation" });
}

const IDLE_ATTEMPTS = 50;
const DRAIN_RUNS = 500;

async function idleRun(env, admin, job) {
  for (let attempt = 0; attempt < IDLE_ATTEMPTS; attempt++) {
    for (let run = 0; run < DRAIN_RUNS; run++) {
      const drained = summarize((await measure(env.logs, env.http, () => runJob(admin, job))).entries);
      if (drained.total.writeDocuments === 0) break;
    }
    const measured = summarize((await measure(env.logs, env.http, () => runJob(admin, job))).entries);
    if (measured.total.writeDocuments === 0) return measured;
  }
  throw new Error(`${job.job} still had work waiting after ${IDLE_ATTEMPTS} tries`);
}

async function soloSession({ env, world, rng }, send) {
  const coach = world.coach;
  const lists = await watchMyLibrary(coach);
  const editor = await new Editor(coach, world.session, { desktop: false }).open();
  const order = editor.page.elements.slice(0, SESSION_EDITS).map((row) => row.publicId);
  const clientId = rng.uuid();
  const result = await metered([coach], env, async () => {
    for (const id of order) {
      const row = editor.page.row(id);
      await send(coach, world.session.publicId, clientId, liveMove(row, rng), row);
      await editor.page.settle();
    }
  });
  editor.close();
  lists.forEach((unsubscribe) => unsubscribe());
  result.metrics.listReruns = ["folders:listTree", "strategies:listForFolder"].reduce(
    (sum, name) => sum + (result.summary.byFunction.get(name)?.runs ?? 0) + (result.summary.byFunction.get(name)?.cachedRuns ?? 0),
    0,
  );
  return result;
}

async function twoPeople({ env, world, rng }, send) {
  const { coach, teammate, session } = world;
  const lists = await watchSharedLibrary(teammate);
  const peer = await new Editor(teammate, session, { desktop: false }).open();
  const rows = (await coach.query("page:getSnapshot", wholePageArgs(session.publicId, session.pages[0]))).elements;
  const clientId = rng.uuid();
  const result = await metered([coach, teammate], env, async () => {
    for (const row of rows.slice(0, PEER_EDITS)) {
      const revision = await send(coach, session.publicId, clientId, liveMove(row, rng), row);
      await peer.page.waitFor((elements) => elements.some((seen) => seen.publicId === row.publicId && seen.revision >= revision));
      await peer.page.settle();
    }
  });
  peer.close();
  lists.forEach((unsubscribe) => unsubscribe());
  return result;
}

async function liveListEdit({ env, world, rng }) {
  const { coach, teammate } = world;
  const strategy = await makeStrategy(coach, rng, { name: "live page list", pageCount: 10, items: 30 });
  await share(coach, teammate, rng, "strategy", strategy.publicId, "editor");
  const strategyPublicId = strategy.publicId;
  const stopList = await coach.watch("strategy:getPageList", { strategyPublicId, accountSubject: COACH.subject });
  const page = await PageWatch.start(coach, strategyPublicId, strategy.pages[0]);
  const rowsOf = async (pagePublicId) =>
    (await coach.query("page:getSnapshot", wholePageArgs(strategyPublicId, pagePublicId))).elements;
  const coachClient = rng.uuid();
  const teammateClient = rng.uuid();
  const moveAndSee = async (device, clientId, row) => {
    const revision = await sendLive(device, strategyPublicId, clientId, liveMove(row, rng));
    await page.waitFor((elements) => elements.some((seen) => seen.publicId === row.publicId && seen.revision >= revision));
    await page.settle();
  };
  const open = await rowsOf(strategy.pages[0]);
  await moveAndSee(coach, coachClient, open[0]);
  const elsewhere = await rowsOf(strategy.pages[5]);
  const result = await metered([coach, teammate], env, async () => {
    await moveAndSee(coach, coachClient, open[1]);
    await moveAndSee(teammate, teammateClient, open[2]);
    await sendLive(teammate, strategyPublicId, teammateClient, liveMove(elsewhere[0], rng));
    await page.settle();
    for (const row of open.slice(3, 13)) await moveAndSee(coach, coachClient, row);
  });
  page.stop();
  stopList();
  const listRow = [...result.summary.byFunction.entries()].find(([name]) => name.includes("getPageList"))?.[1];
  return { ...result, metrics: { ...result.metrics, pageListReruns: listRow?.runs ?? 0 } };
}

const withDocumentsRead = (result) => ({
  ...result,
  metrics: { ...result.metrics, documentsRead: result.summary.total.readDocuments },
});

const launchUnchanged = launchScenario({ changed: false });

export const SESSIONS = {
  libraryOpen: {
    title: "Open the library",
    about:
      "A signed-in user with 150 strategies in 20 folders (five with three subfolders each) opens the library: the folder " +
      "tree with its per-folder summaries (scope all) and My Library's top level, live; then Shared, which swaps the " +
      "strategy list for strategies:listSharedWithMe while the tree stays. The tiles also watch the user's Community " +
      "posts (community:listMine) and read once per sign-in which strategies are Community copies " +
      "(community:listMyCopies). This is all the web build reads; a desktop launch also walks the library " +
      "(launchUnchanged).",
    world: "team",
    async run({ env, world }) {
      await freshenLists(world);
      const coach = world.coach;
      const result = await metered([coach], env, async () => {
        const [tree, mine, posts] = await watchMyLibrary(coach);
        await coach.query("community:listMyCopies", {});
        mine();
        const shared = await coach.watch("strategies:listSharedWithMe", { includeAgentTypes: true });
        tree();
        posts();
        shared();
      });
      return withDocumentsRead(result);
    },
  },

  launchUnchanged: {
    title: "Desktop launch, nothing changed",
    about:
      "The desktop app connects and refreshes the copy it keeps of every strategy it can open, each copy a day to a " +
      "week old and none changed: listInventory, listSharedWithMe, the shared folder tree and each shared folder's list " +
      "(strategy_copy_provider.dart _listStrategies), then strategy:listContentVersions in batches of 100. No strategy " +
      "is read again.",
    ...launchUnchanged,
    run: async (args) => withDocumentsRead(await launchUnchanged.run(args)),
  },

  launchOneChanged: {
    title: "Desktop launch, one strategy changed",
    about:
      "The same launch after a teammate moved one agent in a 4-page, 240-item strategy: the walk and the version check, " +
      "then strategy:getFullSnapshot of the one that changed.",
    ...launchScenario({ changed: true }),
  },

  launchWeekly: {
    title: "Desktop launch, copies a week old",
    about:
      "The launch once every copy is older than a week (strategyCopyFullReadMaxAge), when the desktop app reads every " +
      "strategy whole again, changed or not: the walk, then strategy:getFullSnapshot for each. The library holds the " +
      "150 small strategies, the 4-page and 20-page strategies and the ones shared with the user.",
    ...launchScenario({ rereadAll: true }),
  },

  openTypical: openScenario(
    "typical",
    "Open a typical strategy cold",
    "Desktop opens a strategy of 4 pages and 60 items a page that nothing has read since it last changed: getShell and " +
      "page:getSnapshot of the first page read once, then both watched (the page whole until it changes), " +
      "presence:issueRoomPass, pages:listTrashed for the pages bar, and strategy:getFullSnapshot for the copy desktop " +
      "keeps (StrategyCopyRefresher.keepOpenedStrategy). The web build makes the same calls but the last.",
  ),

  openLarge: openScenario(
    "large",
    "Open a large strategy cold",
    "The same open on a strategy of 20 pages and 300 items a page, one item in ten a freehand drawing of 250 points.",
  ),

  pageListTypical: pageListScenario(
    "typical",
    "Read a typical strategy's page list",
    "One strategy:getPageList of a strategy of 4 pages after it changed: the strategy row, its live pages in order and " +
      "each page's settings, read together. No shipped client calls it; the cloud queue will read it where today's " +
      "editor reads strategy:getShell. The note gives getShell's cost on the same strategy.",
  ),

  pageListLarge: pageListScenario(
    "large",
    "Read a large strategy's page list",
    "The same read on a strategy of 20 pages.",
  ),

  pageListTrash0: trashedPageListScenario(0),
  pageListTrash5: trashedPageListScenario(5),
  pageListTrash50: trashedPageListScenario(50),

  pageSwitchNew: {
    title: "Switch to a page not yet read",
    about:
      "With a typical strategy open on its third page, the user goes to the fourth: the page watch stops, page:getSnapshot " +
      "is read once, then watched whole (RemoteEditorSnapshotNotifier.setActivePage).",
    world: "team",
    async run({ env, world }) {
      await rename(world.typical);
      const editor = await new Editor(world.coach, world.typical, { desktop: false }).open(world.typical.pages[2]);
      const result = await metered([world.coach], env, () => editor.switchPage(world.typical.pages[3]));
      editor.close();
      return result;
    },
  },

  pageSwitchBack: {
    title: "Switch back to a page already read",
    about:
      "Then back to the third page, unchanged since it was read seconds earlier: the same two calls. The server answers " +
      "both from its query cache, so they read nothing; neither client keeps the page it left.",
    world: "team",
    async run({ env, world }) {
      await rename(world.typical);
      const editor = await new Editor(world.coach, world.typical, { desktop: false }).open(world.typical.pages[2]);
      await editor.switchPage(world.typical.pages[3]);
      const result = await metered([world.coach], env, () => editor.switchPage(world.typical.pages[2]));
      editor.close();
      return result;
    },
  },

  reopenDesktop: {
    title: "Reopen an unchanged strategy on desktop",
    about:
      "Desktop closes a typical strategy and opens it again with nothing changed. It reads the shell and page from the " +
      "server as on a cold open, and reads the whole strategy again for its copy without checking its content version " +
      "first. Measured within seconds of the first open, so the server answers unchanged queries from its cache; once " +
      "the cache has dropped them a reopen costs what a cold open does.",
    ...reopenScenario(true),
  },

  reopenWeb: {
    title: "Reopen an unchanged strategy on the web",
    about: "The same reopen on the web build, which keeps no copy and so makes no full read.",
    ...reopenScenario(false),
  },

  soloSession: {
    title: "Edit alone: 50 moves on one page",
    about:
      "A typical strategy open on its first page with My Library's tree and top-level list live behind the editor. The " +
      "user moves 50 different items one at a time, each sent alone as the op queue sends an edit made more than 180 ms " +
      "after the last: one live element.patch carrying the whole payload and the names of the moved fields. The first " +
      "edit re-runs the whole page and the editor switches to watching it in slices, as watchPageSnapshot does. " +
      "Re-runs are counted on the wire, so a move that re-ran slices without changing what they return would show " +
      "only in bytes read and function calls.",
    world: "team",
    run: (context) => soloSession(context, sendLive),
  },

  soloSessionStore: {
    title: "Edit alone, sent by the cloud store's sender",
    about:
      "soloSession's 50 moves, each sent 180 ms after it is made as the store sender sends it, opted in to ACCOUNT_MISMATCH, one applyBatch " +
      "per move in the op's live form. It measures what the server spends on the cloud store's sender's call pattern; " +
      "it does not run the Dart sender, whose own call count for these moves test/library_store/cloud_sender_test.dart " +
      "checks.",
    world: "team",
    run: async (context) => withSenderCounts(await soloSession(context, sendFromStore)),
  },

  drawingMove: {
    title: "Move a 2,000-point freehand drawing",
    about:
      "One live element.patch moving a freehand drawing of 2,000 points on a 60-item page the editor already watches in " +
      "slices. A move shifts every point, so its fields are listOfPoints and boundingBox and the patch carries the whole " +
      "drawing: sending only changed fields would send the same points. The one query re-run is the slice that holds " +
        "the drawing.",
    world: "team",
    async run({ env, world, rng }) {
      const coach = world.coach;
      const editor = await new Editor(coach, world.sketch, { desktop: false }).open();
      const clientId = rng.uuid();
      const warmUp = editor.page.elements.find((row) => row.payload.kind === "agent");
      await sendLive(coach, world.sketch.publicId, clientId, liveMove(warmUp, rng));
      await editor.page.settle();
      const result = await metered([coach], env, () =>
        sendLive(coach, world.sketch.publicId, clientId, liveMove(editor.page.row(world.sketch.drawingId), rng)),
      );
      editor.close();
      return result;
    },
  },

  twoPeople: {
    title: "Two people on one page",
    about:
      "A teammate with edit access has the typical strategy's first page open, with Shared's lists live behind their " +
      "editor, while its owner moves 20 items one at a time. The owner's device holds no live queries here, so every " +
      "re-run counted is the teammate's; the owner's own are soloSession's. Each edit waits until the teammate's page " +
      "shows it.",
    world: "team",
    run: (context) => twoPeople(context, sendLive),
  },

  storeReadPage: {
    title: "The store's sender reads a page for itself",
    about:
      "One page:getSnapshot of the typical strategy's first page (60 items), named for the coach's account as the " +
      "store's sender reads a page the queue asks for: a whole-row write after an answer at a revision it did not " +
      "predict, or a page whose landed work it retires. Read after the strategy changed, so the server reads it.",
    world: "team",
    async run({ env, world }) {
      await rename(world.typical);
      return metered([world.coach], env, () =>
        namedPage(world.coach, world.typical.publicId, world.typical.pages[0]),
      );
    },
  },

  storeReadPageDelete: {
    title: "The store's sender reads before a page delete",
    about:
      "A page delete waits for the page list and the page read since this device last changed them. The sender reads " +
      "them, named for the coach's account, one per step: strategy:getPageList, then page:getSnapshot of the page " +
      "(the typical strategy's first page, 60 items). After a send is refused because edit access was removed, the " +
      "same page-list read confirms edit access when it returns an owner or editor role, and adopting a strategy " +
      "reads it first.",
    world: "team",
    async run({ env, world }) {
      await rename(world.typical);
      return metered([world.coach], env, async () => {
        await namedPageList(world.coach, world.typical.publicId);
        await namedPage(world.coach, world.typical.publicId, world.typical.pages[0]);
      });
    },
  },

  storePageRestore: {
    title: "The store's sender restores a deleted page",
    about:
      "The coach deletes the typical strategy's second page (60 items), then the store's sender restores it with one " +
      "page.restore op through ops:applyBatch. Only the restore is metered: it puts the page back at its place among " +
      "the live pages, renumbers the page order and refreshes the strategy's agent summary once.",
    world: "team",
    async run({ env, world, rng }) {
      const coach = world.coach;
      const strategyPublicId = world.typical.publicId;
      const pagePublicId = world.typical.pages[1];
      const clientId = rng.uuid();
      const shell = await coach.query("strategy:getShell", { strategyPublicId });
      const [deleted] = await coach.applyBatch(strategyPublicId, clientId, [
        { opId: rng.uuid(), type: "page.delete", pagePublicId, expectedStrategyRevision: shell.header.revision },
      ]);
      if (deleted.status !== "applied") throw new Error(`The page delete was ${deleted.status}`);
      return metered([coach], env, async () => {
        const [restored] = await coach.applyBatch(strategyPublicId, clientId, [
          { opId: rng.uuid(), type: "page.restore", pagePublicId },
        ]);
        if (restored.status !== "applied") throw new Error(`The restore was ${restored.status}`);
      });
    },
  },

  storeLivesReads: {
    title: "An op that names its row's life reads nothing more",
    about:
      "One op of each kind (an element and a lineup group added, patched and deleted, a page's settings and name " +
      "patched, the strategy renamed, a page added and reordered), sent once without sendsLives and once with it " +
      "and the life of the row whose revision the op checks, on two strategies made alike. The server takes each " +
      "row's life from the row its apply already reads, so each op with lives reads the same documents as without; " +
      "the run fails if any reads more.",
    world: "team",
    async run({ env, world, rng }) {
      const coach = world.coach;
      const make = async () => {
        const strategy = await createStrategy(coach, rng, { name: "Lives", pageCount: 1 });
        const list = await namedPageList(coach, strategy.publicId);
        const page = await namedPage(coach, strategy.publicId, strategy.pages[0]);
        return {
          ...strategy,
          strategyLife: list.header.createdAt,
          pageLife: page.page.createdAt,
          contentLife: page.content.createdAt,
        };
      };
      const plain = await make();
      const opted = await make();
      const steps = (strategy, lives) => {
        const page = strategy.pages[0];
        const element = `${strategy.publicId}-e`;
        const group = `${strategy.publicId}-g`;
        const lineupPayload = {
          kind: "lineups",
          payloadVersion: 1,
          data: {
            id: group,
            origins: [{ id: "o", agent: { id: "agent-o", type: "sova", position: { dx: 0, dy: 0 }, lineUpID: "o" } }],
            landings: [{ id: "l", ability: { id: "ability-l", position: { dx: 0, dy: 0 }, lineUpID: "l" } }],
            links: [{ id: group, originId: "o", landingId: "l", name: "", youtubeLink: "", notes: "", images: [] }],
          },
        };
        const agent = (dx) => ({ kind: "agent", payloadVersion: 1, data: { id: element, type: "jett", position: { dx, dy: 0 } } });
        const life = (value) => (lives && value !== undefined ? { expectedLife: value } : {});
        return [
          (known) => ({ opId: rng.uuid(), type: "element.add", elementPublicId: element, pagePublicId: page, payload: agent(0), sortIndex: 0 }),
          (known) => ({ opId: rng.uuid(), type: "element.patch", elementPublicId: element, payload: agent(40), sortIndex: 0, expectedElementRevision: 1, ...life(known.element) }),
          (known) => ({ opId: rng.uuid(), type: "lineup.add", lineupPublicId: group, pagePublicId: page, payload: lineupPayload, sortIndex: 1 }),
          (known) => ({ opId: rng.uuid(), type: "lineup.patch", lineupPublicId: group, payload: lineupPayload, sortIndex: 2, expectedLineupRevision: 1, ...life(known.group) }),
          (known) => ({ opId: rng.uuid(), type: "pageContent.patch", pagePublicId: page, settings: { agentSize: 2, abilitySize: 1, useNeutralTeamColors: false }, expectedPageContentRevision: 1, ...life(strategy.contentLife) }),
          (known) => ({ opId: rng.uuid(), type: "page.patch", pagePublicId: page, payload: { name: "Renamed" }, expectedPageRevision: 1, ...life(strategy.pageLife) }),
          (known) => ({ opId: rng.uuid(), type: "strategy.patch", payload: { name: "Renamed" }, expectedStrategyRevision: known.strategyRevision, ...life(strategy.strategyLife) }),
          (known) => ({ opId: rng.uuid(), type: "page.add", pagePublicId: `${strategy.publicId}-p2`, payload: { name: "Page 2", isAttack: true }, sortIndex: 1, expectedStrategyRevision: known.strategyRevision + 1, ...life(strategy.strategyLife) }),
          (known) => ({ opId: rng.uuid(), type: "page.reorder", pagePublicId: `${strategy.publicId}-p2`, sortIndex: 0, expectedStrategyRevision: known.strategyRevision + 2, ...life(strategy.strategyLife) }),
          (known) => ({ opId: rng.uuid(), type: "element.delete", elementPublicId: element, pagePublicId: page, expectedElementRevision: 2, ...life(known.element) }),
          (known) => ({ opId: rng.uuid(), type: "lineup.delete", lineupPublicId: group, pagePublicId: page, expectedLineupRevision: 2, ...life(known.group) }),
        ];
      };
      const run = async (strategy, lives) => {
        const known = {
          strategyRevision: (await coach.query("strategy:getShell", { strategyPublicId: strategy.publicId })).header.revision,
        };
        const reads = [];
        const clientId = rng.uuid();
        for (const step of steps(strategy, lives)) {
          const op = step(known);
          let results;
          const measured = await measure(env.logs, env.http, async () => {
            results = await coach.applyBatch(strategy.publicId, clientId, [op], { sendsLives: lives });
          });
          if (op.type === "element.add") known.element = results[0].appliedLife;
          if (op.type === "lineup.add") known.group = results[0].appliedLife;
          const batch = summarize(measured.entries).byFunction.get("ops:applyBatch");
          reads.push({ type: op.type, documents: batch?.readDocuments ?? 0, bytes: batch?.readBytes ?? 0 });
        }
        return reads;
      };
      const without = await run(plain, false);
      const withLives = await run(opted, true);
      const extra = withLives.map((step, index) => step.documents - without[index].documents);
      const worse = withLives.filter((_, index) => extra[index] > 0);
      if (worse.length > 0) {
        throw new Error(
          `ops with lives read more documents than without: ${worse
            .map((step, index) => `${step.type} +${extra[withLives.indexOf(step)]}`)
            .join(", ")}`,
        );
      }
      return {
        summary: summarize([]),
        notes: withLives.map(
          (step, index) => `${step.type}: ${step.documents} documents with lives, ${without[index].documents} without`,
        ),
        metrics: {
          documentsReadWithLives: withLives.reduce((sum, step) => sum + step.documents, 0),
          documentsReadWithout: without.reduce((sum, step) => sum + step.documents, 0),
          extraDocumentsRead: extra.reduce((sum, value) => sum + value, 0),
        },
      };
    },
  },

  storeSoloSessionRetire: {
    title: "Edit alone with no editor open, sent and retired by the store's sender",
    about:
      "soloSession's 50 moves sent by the store's sender with nothing watching: five bursts of ten with a minute's " +
      "pause after each. The loop does not wait the pauses out; it does what they change for the sender: after each " +
      "pause the server time it held is too old, so the burst's first move goes checked, and the touched page is read " +
      "to retire landed work after the first pause and the last, not again within five minutes, so twice in all " +
      "(test/library_store/cloud_sender_test.dart counts the same). The reads stand in for a source of results until " +
      "the editor's page results come through the store.",
    world: "team",
    async run({ env, world, rng }) {
      const coach = world.coach;
      const session = world.session;
      const rows = (await coach.query("page:getSnapshot", wholePageArgs(session.publicId, session.pages[0]))).elements;
      const clientId = rng.uuid();
      const perBurst = SESSION_EDITS / STORE_BURSTS;
      const result = await metered([coach], env, async () => {
        for (let burst = 0; burst < STORE_BURSTS; burst++) {
          for (const row of rows.slice(burst * perBurst, (burst + 1) * perBurst)) {
            await sendFromStore(coach, session.publicId, clientId, liveMove(row, rng), row);
          }
          heldTimes.delete(clientId);
          if (burst === 0 || burst === STORE_BURSTS - 1) {
            await namedPage(coach, session.publicId, session.pages[0]);
          }
        }
      });
      return withSenderCounts(result);
    },
  },

  storeLiveBasis: {
    title: "The store's sender inside and outside the server's window",
    about:
      "Ten moves on one page sent by the store's sender, opted in to the server's window for unchecked changes. The " +
      "first, after a quiet start, goes checked with its fields' values as the base; the next nine go unchecked, each " +
      "carrying the server time from the answer before it. Then one move whose call is held past the window: the " +
      "server refuses it whole (UNCHECKED_OUTSIDE_WINDOW) before reading the strategy, and the sender sends it again " +
      "checked under the same op id.",
    world: "team",
    async run({ env, world, rng }) {
      const coach = world.coach;
      const session = world.session;
      const rows = (await coach.query("page:getSnapshot", wholePageArgs(session.publicId, session.pages[0]))).elements;
      const clientId = rng.uuid();
      const result = await metered([coach], env, async () => {
        for (const row of rows.slice(0, LIVE_BASIS_EDITS)) {
          await sendFromStore(coach, session.publicId, clientId, liveMove(row, rng), row);
        }
        const row = rows[LIVE_BASIS_EDITS];
        const held = liveMove(row, rng);
        let refused = false;
        try {
          await coach.applyBatch(session.publicId, clientId, [held], {
            includeWasApplied: true,
            readsAccountMismatch: true,
            sendsLiveBasis: true,
            liveBasis: heldTimes.get(clientId).serverTime - 31000,
          });
        } catch (error) {
          if (!String(error).includes("UNCHECKED_OUTSIDE_WINDOW")) throw error;
          refused = true;
        }
        if (!refused) throw new Error("a batch held past the window was not refused");
        heldTimes.delete(clientId);
        await sendFromStore(coach, session.publicId, clientId, held, row);
      });
      result.expectedFailures = { "ops:applyBatch": 1 };
      return withSenderCounts(result);
    },
  },

  twoPeopleStoreLives: {
    title: "Two people on one page, sent by the cloud store's sender naming lives",
    about:
      "twoPeople's 20 moves by the owner, each sent 180 ms after it is made as the store sender sends it, opted in to " +
      "ACCOUNT_MISMATCH, one applyBatch per move in the op's live form, while the teammate watches the page. Each op " +
      "names its row's life and the batch the strategy's (sendsLives, strategyLife, expectedLife), so the server checks " +
      "both before it applies. It measures the server's side of that call pattern, not the Dart sender, whose own call " +
      "count test/library_store/cloud_sender_test.dart checks.",
    world: "team",
    run: async (context) => {
      const { coach, session } = context.world;
      const list = await coach.query("strategy:getPageList", { strategyPublicId: session.publicId });
      strategyLives.set(session.publicId, list.header.createdAt);
      return withSenderCounts(await twoPeople(context, sendFromStoreWithLives));
    },
  },

  editorIdleHour: {
    title: "An editor left open for an hour",
    about:
      "A typical strategy open with My Library behind it and no edits for an hour. The only call it makes is " +
      "presence:issueRoomPass, renewed every 150 s (half the 5-minute pass, presence_room.dart _scheduleRenewal): one " +
      "renewal is measured and counted 24 times. Its live queries re-run only when something they read changes.",
    world: "team",
    async run({ env, world }) {
      const coach = world.coach;
      const lists = await watchMyLibrary(coach);
      const editor = await new Editor(coach, world.typical, { desktop: false }).open();
      const result = await metered([coach], env, () =>
        coach.mutation("presence:issueRoomPass", { strategyPublicId: world.typical.publicId }),
      );
      editor.close();
      lists.forEach((unsubscribe) => unsubscribe());
      const hour = {};
      for (const [metric, value] of Object.entries(result.metrics)) hour[metric] = value * ROOM_PASS_RENEWALS_PER_HOUR;
      result.metrics = {
        callsPerHour: hour.functionCalls,
        readBytesPerHour: hour.readBytes,
        writeBytesPerHour: hour.writeBytes,
        sentBytesPerHour: hour.sentBytes,
        queryReruns: result.metrics.queryReruns,
      };
      return result;
    },
  },

  idleHour: {
    title: "Nobody uses the app for an hour",
    about:
      "What the deployment's scheduled jobs (convex/crons.ts) cost in an hour with nothing for them to do: each job is " +
      "run once with nothing waiting for it, and counted as many times as its interval runs it in an hour " +
      "(fold-content-changes 30, fold-community-counts 12, the hourly ones once, the daily ones 1/24). A job's calls " +
      "include the functions it calls.",
    world: "team",
    async run({ env, projectDir }) {
      requireOwnBackend(env, "idleHour");
      const admin = new ConvexHttpClient(env.url, { skipConvexDeploymentUrlCheck: true });
      admin.setAdminAuth(env.adminKey);
      const total = { calls: 0, readBytes: 0, writeBytes: 0, actionMbSeconds: 0 };
      const byFunction = new Map();
      const notes = [];
      for (const job of cronJobs(projectDir)) {
        const measured = await idleRun(env, admin, job);
        const calls = measured.total.runs + measured.total.cachedRuns;
        total.calls += calls * job.perHour;
        total.readBytes += measured.total.readBytes * job.perHour;
        total.writeBytes += measured.total.writeBytes * job.perHour;
        total.actionMbSeconds += measured.total.actionMbSeconds * job.perHour;
        for (const [fn, row] of measured.byFunction) byFunction.set(fn, row);
        notes.push(
          `${job.job}: ${job.perHour.toFixed(2)} runs an hour, ${calls} call(s) and ${measured.total.readBytes} B read a run`,
        );
      }
      notes.push(
        `scheduled actions: ${(total.actionMbSeconds / 1024).toFixed(4)} GB-seconds an hour of local run time ` +
          "(not budgeted: run time varies with the machine)",
      );
      return {
        summary: { total: {}, byFunction },
        notes,
        metrics: {
          callsPerHour: Math.round(total.calls),
          readBytesPerHour: Math.round(total.readBytes),
          writeBytesPerHour: Math.round(total.writeBytes),
        },
      };
    },
  },
  openFive: {
    title: "Open a 5-page strategy cold",
    about:
      "Desktop opens a strategy of 5 pages and 60 items a page that nothing has read since it last changed, as " +
      "openTypical does: getShell and the first page read once, then both watched, presence:issueRoomPass, " +
      "pages:listTrashed, and strategy:getFullSnapshot for the copy desktop keeps. openFiveStore is the same open " +
      "with the cloud store's switch on.",
    ...fivePageOpen(false),
  },

  openFiveStore: {
    title: "Open a 5-page strategy cold, the store's editor",
    about:
      "The same open as the editor of a store-owned strategy makes it: strategy:getPageList and the first page " +
      "watched with the account named (the store draws the first answers, so neither is read once first), " +
      "presence:issueRoomPass and pages:listTrashed. No getShell and no strategy:getFullSnapshot: the page list " +
      "replaces the shell, and the store is the copy desktop keeps, holding each page once it has been shown.",
    ...fivePageOpen(true),
  },

  openFiveStoreTrash: {
    title: "Open a 5-page strategy cold, the store's editor, 5 pages in the trash",
    about:
      "openFiveStore's open on a strategy of 5 live pages of 60 items and 5 deleted ones of 60 items, with the page " +
      "list watched with includeTrashed: the store's first open of a strategy with pages in the trash once it asks " +
      "for them. pages:listTrashed is still read, as the store's editor reads it today.",
    world: "team",
    async run({ env, world, rng }) {
      const strategy = await makeStrategy(world.coach, rng, { name: "five pages, store, trash", pageCount: 10, items: 60 });
      await trashPages(world.coach, strategy.publicId, strategy.pages.slice(5), rng);
      await rename(strategy);
      const editor = new StoreEditor(world.coach, strategy, { includeTrashed: true });
      const result = await metered([world.coach], env, () => editor.open());
      editor.close();
      return result;
    },
  },

  reopenFive: {
    title: "Reopen an unchanged 5-page strategy",
    about:
      "openFive's strategy closed and opened again within seconds with nothing changed, so the server answers " +
      "unchanged queries from its cache.",
    ...fivePageReopen(false),
  },

  reopenFiveStore: {
    title: "Reopen an unchanged 5-page strategy, the store's editor",
    about:
      "The same reopen by the store's editor. The store already holds the list and the page, so it draws them at " +
      "once; the two watches start behind the drawing and their answers come from the cache.",
    ...fivePageReopen(true),
  },

  pageSwitchFive: {
    title: "Switch pages in a 5-page strategy",
    about:
      "With a 5-page strategy open on its third page, the user goes to the fourth, not yet read: page:getSnapshot read " +
      "once, then watched whole, as pageSwitchNew.",
    ...fivePageSwitch(false),
  },

  pageSwitchFiveStore: {
    title: "Switch pages in a 5-page strategy, the store's editor",
    about:
      "The same switch by the store's editor: the page watched with the account named, its first answer drawn, " +
      "with no read before the watch.",
    ...fivePageSwitch(true),
  },

  oneEditFive: {
    title: "One edit in a 5-page strategy",
    about:
      "A 5-page strategy open on its first page, one agent moved: one live element.patch, and the page watch re-run " +
      "until the move shows, switching to slices as the first edit does.",
    ...fivePageEdit(false),
  },

  oneEditFiveStore: {
    title: "One edit in a 5-page strategy, the store's editor",
    about:
      "The same move by the store's editor, sent 180 ms after it is made by the store's sender naming lives, the " +
      "page watched with the account named. It measures the server's side of that call pattern; the Dart sender's " +
      "own call count is checked in test/library_store/cloud_sender_test.dart.",
    ...fivePageEdit(true),
  },

  liveListEdit: {
    title: "Item edits under a live page list",
    about:
      "A 10-page strategy of 30 items a page, shared with a teammate, open in an editor that watches " +
      "strategy:getPageList with its account (as the store's editor does with the switch on) and its first page in " +
      "slices. One own move, one teammate's move on that page, one on another page, then ten own moves. An item edit " +
      "writes only its element row and an operation event, which no list query reads, so the list must not re-run: " +
      "the bill for a live list depends on it.",
    world: "team",
    run: liveListEdit,
  },

  ...trashedListEditScenarios(),

};

export const STORE_BESIDE_TODAY = [
  ["openFiveStore", "openFive"],
  ["reopenFiveStore", "reopenFive"],
  ["pageSwitchFiveStore", "pageSwitchFive"],
  ["oneEditFiveStore", "oneEditFive"],
];

seedTeam.ownBackendOnly = true;
