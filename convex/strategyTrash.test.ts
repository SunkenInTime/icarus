import {
  convexTest,
  type TestConvexForDataModel,
  type TestConvexForDataModelAndIdentity,
} from "convex-test";
import { makeFunctionReference } from "convex/server";
import { afterEach, beforeAll, beforeEach, describe, expect, test, vi } from "vitest";
import type { DataModel } from "./_generated/dataModel";
import { markAssetReferencesReady } from "./lib/assetReferences";
import { CURRENT_CLOUD_PROTOCOL_VERSION } from "./lib/cloudProtocol";
import { TRASH_RETENTION_MS } from "./lib/entities";
import { UNKNOWN_DISPLAY_NAME } from "./lib/profile";
import schema from "./schema";
import { purgeFromTrash, purgeTrashedStrategies } from "./strategyTrash.helpers";
import { modules } from "./test.setup";

const ref = {
  ensureCurrentUser: makeFunctionReference<"mutation">("users:ensureCurrentUser"),
  create: makeFunctionReference<"mutation">("strategies:createWithInitialPage"),
  createPlain: makeFunctionReference<"mutation">("strategies:create"),
  duplicate: makeFunctionReference<"mutation">("strategies:duplicate"),
  delete: makeFunctionReference<"mutation">("strategies:delete"),
  restore: makeFunctionReference<"mutation">("strategies:restore"),
  listTrashed: makeFunctionReference<"query">("strategies:listTrashed"),
  listForFolder: makeFunctionReference<"query">("strategies:listForFolder"),
  listInventory: makeFunctionReference<"query">("strategies:listInventory"),
  listSharedWithMe: makeFunctionReference<"query">("strategies:listSharedWithMe"),
  getHeader: makeFunctionReference<"query">("strategies:getHeader"),
  update: makeFunctionReference<"mutation">("strategies:update"),
  move: makeFunctionReference<"mutation">("strategies:move"),
  abandonMove: makeFunctionReference<"mutation">("strategies:abandonMove"),
  getShell: makeFunctionReference<"query">("strategy:getShell"),
  getFullSnapshot: makeFunctionReference<"query">("strategy:getFullSnapshot"),
  listContentVersions: makeFunctionReference<"query">("strategy:listContentVersions"),
  applyBatch: makeFunctionReference<"mutation">("ops:applyBatch"),
  createFolder: makeFunctionReference<"mutation">("folders:create"),
  deleteFolder: makeFunctionReference<"mutation">("folders:delete"),
  listTree: makeFunctionReference<"query">("folders:listTree"),
  createShare: makeFunctionReference<"mutation">("shares:create"),
  redeemShare: makeFunctionReference<"mutation">("shares:redeem"),
  resolveShare: makeFunctionReference<"query">("shares:resolve"),
  previewShare: makeFunctionReference<"query">("shares:preview"),
  createInvite: makeFunctionReference<"mutation">("invites:create"),
  getInvite: makeFunctionReference<"query">("invites:get"),
  redeemInvite: makeFunctionReference<"mutation">("invites:redeem"),
  publish: makeFunctionReference<"mutation">("community:publish"),
  updatePost: makeFunctionReference<"mutation">("community:updatePost"),
  getSourceChanged: makeFunctionReference<"query">("community:getSourceChanged"),
  listPostable: makeFunctionReference<"query">("community:listPostable"),
  listMyCopies: makeFunctionReference<"query">("community:listMyCopies"),
  copyPost: makeFunctionReference<"mutation">("community:copyPost"),
};

type Harness = TestConvexForDataModel<DataModel>;
type RootHarness = TestConvexForDataModelAndIdentity<DataModel>;

const protocol = { clientProtocolVersion: CURRENT_CLOUD_PROTOCOL_VERSION };
const start = Date.UTC(2026, 11, 1, 12, 0, 0);

beforeAll(() => {
  process.env.R2_ACCOUNT_ID = "strategy-trash-account";
  process.env.R2_BUCKET = "strategy-trash-bucket";
  process.env.R2_ACCESS_KEY_ID = "strategy-trash-access-key";
  process.env.R2_SECRET_ACCESS_KEY = "strategy-trash-secret";
  process.env.R2_PUBLIC_BASE_URL = "https://assets.strategy-trash.test";
  process.env.R2_S3_ENDPOINT = "https://strategy-trash.r2.test";
});

beforeEach(() => {
  vi.useFakeTimers();
  vi.setSystemTime(start);
});

afterEach(() => {
  vi.useRealTimers();
  vi.unstubAllGlobals();
});

function identity(subject: string, name: string = subject) {
  return {
    issuer: "https://strategy-trash.test",
    subject,
    tokenIdentifier: `strategy-trash|${subject}`,
    name,
  };
}

function errorCode(error: unknown): unknown {
  const data = (error as { data?: unknown }).data;
  return (typeof data === "string" ? JSON.parse(data) : data)?.code;
}

async function expectCode(promise: Promise<unknown>, code: string) {
  const error = await promise.then(
    () => null,
    (caught: unknown) => caught,
  );
  expect(error).not.toBeNull();
  expect(errorCode(error)).toBe(code);
}

async function harness() {
  const t = convexTest(schema, modules);
  await t.run(markAssetReferencesReady);
  const owner = t.withIdentity(identity("owner", "Owner"));
  const other = t.withIdentity(identity("other", "Other"));
  for (const user of [owner, other]) {
    await user.mutation(ref.ensureCurrentUser, protocol);
  }
  return { t, owner, other };
}

async function settle(t: RootHarness) {
  await t.finishAllScheduledFunctions(vi.runAllTimers);
}

async function create(
  as: Harness,
  publicId: string,
  options: { folderPublicId?: string; unfinishedMove?: boolean } = {},
) {
  return await as.mutation(ref.create, {
    ...protocol,
    publicId,
    name: `Strategy ${publicId}`,
    mapData: "ascent",
    initialPagePublicId: `${publicId}-p1`,
    initialPageName: "Page 1",
    initialPageIsAttack: true,
    ...(options.folderPublicId === undefined
      ? {}
      : { folderPublicId: options.folderPublicId }),
    ...(options.unfinishedMove === true ? { unfinishedMove: true } : {}),
  });
}

async function folder(as: Harness, publicId: string, parentFolderPublicId?: string) {
  await as.mutation(ref.createFolder, {
    ...protocol,
    publicId,
    name: `Folder ${publicId}`,
    ...(parentFolderPublicId === undefined ? {} : { parentFolderPublicId }),
  });
}

async function row(t: RootHarness, publicId: string) {
  return await t.run(async (ctx) =>
    ctx.db
      .query("strategies")
      .withIndex("by_publicId", (q) => q.eq("publicId", publicId))
      .first(),
  );
}

async function trash(t: RootHarness, as: Harness, publicId: string) {
  return await as.mutation(ref.delete, {
    ...protocol,
    strategyPublicId: publicId,
    expectedRevision: (await row(t, publicId))!.revision,
  });
}

async function restore(as: Harness, publicId: string) {
  return await as.mutation(ref.restore, { ...protocol, strategyPublicId: publicId });
}

async function share(
  owner: Harness,
  reader: Harness,
  target: { targetType: "strategy" | "folder"; targetPublicId: string },
  token: string,
  role: "viewer" | "editor" = "editor",
) {
  await owner.mutation(ref.createShare, { ...protocol, ...target, token, role });
  await reader.mutation(ref.redeemShare, { ...protocol, token });
}

async function addAgent(as: Harness, publicId: string, elementId: string) {
  await as.mutation(ref.applyBatch, {
    ...protocol,
    strategyPublicId: publicId,
    clientId: "device",
    ops: [
      {
        opId: `add-${elementId}`,
        type: "element.add",
        elementPublicId: elementId,
        pagePublicId: `${publicId}-p1`,
        payload: {
          kind: "agent",
          payloadVersion: 1,
          data: { id: elementId, type: "sova" },
        },
        sortIndex: 0,
      },
    ],
  });
}

function publicIds(list: { publicId: string }[]) {
  return list.map((item) => item.publicId).sort();
}

describe("deleting a strategy puts it in the trash", () => {
  test("it keeps its row, revision, updatedAt, sharing and content, and records who deleted it", async () => {
    const { t, owner, other } = await harness();
    await create(owner, "s");
    await addAgent(owner, "s", "s-agent");
    await share(owner, other, { targetType: "strategy", targetPublicId: "s" }, "s-link");
    await owner.mutation(ref.createInvite, {
      ...protocol,
      strategyPublicId: "s",
      token: "s-invite",
      role: "viewer",
    });
    const before = (await row(t, "s"))!;
    vi.setSystemTime(start + 5_000);

    await expect(trash(t, owner, "s")).resolves.toEqual({ ok: true });
    await settle(t);

    const after = (await row(t, "s"))!;
    const ownerUser = await t.run(async (ctx) =>
      (await ctx.db.query("users").collect()).find(
        (user) => user.externalId === "strategy-trash|owner",
      ),
    );
    expect(after).toMatchObject({
      revision: before.revision,
      updatedAt: before.updatedAt,
      deletedAt: start + 5_000,
      deletedBy: ownerUser!._id,
    });
    const kept = await t.run(async (ctx) => ({
      pages: (await ctx.db.query("pages").collect()).length,
      elements: (await ctx.db.query("elements").collect()).length,
      collaborators: (await ctx.db.query("strategyCollaborators").collect()).length,
      shareLinks: (await ctx.db.query("shareLinks").collect()).length,
      invites: (await ctx.db.query("inviteTokens").collect()).length,
      summaries: (await ctx.db.query("strategyAgentSummaries").collect()).length,
    }));
    expect(kept).toEqual({
      pages: 1,
      elements: 1,
      collaborators: 1,
      shareLinks: 1,
      invites: 1,
      summaries: 1,
    });
  });

  test("a strategy a move left unfinished is deleted for good", async () => {
    const { t, owner } = await harness();
    await create(owner, "moving", { unfinishedMove: true });
    await trash(t, owner, "moving");
    await settle(t);
    expect(await row(t, "moving")).toBeNull();
    expect(await owner.query(ref.listTrashed, {})).toEqual([]);
  });

  test("abandonMove still deletes only unfinished moves, and finds a trashed strategy finished", async () => {
    const { t, owner } = await harness();
    await create(owner, "s");
    await trash(t, owner, "s");
    await expect(
      owner.mutation(ref.abandonMove, { ...protocol, strategyPublicId: "s" }),
    ).resolves.toEqual({ ok: true, outcome: "finished" });
    expect((await row(t, "s"))!.deletedAt).toBe(start);
  });

  test("deleting it again, or as a collaborator, is refused", async () => {
    const { t, owner, other } = await harness();
    await create(owner, "s");
    await share(owner, other, { targetType: "strategy", targetPublicId: "s" }, "s-link");
    await expectCode(trash(t, other, "s"), "FORBIDDEN");
    const revision = (await row(t, "s"))!.revision;
    await trash(t, owner, "s");
    await expectCode(
      owner.mutation(ref.delete, {
        ...protocol,
        strategyPublicId: "s",
        expectedRevision: revision,
      }),
      "NOT_FOUND",
    );
  });
});

describe("a strategy in the trash reads as not found", () => {
  test("library lists, folder counts and the inventory leave it out", async () => {
    const { t, owner, other } = await harness();
    await folder(owner, "f");
    await create(owner, "root-live");
    await create(owner, "root-gone");
    await create(owner, "f-live", { folderPublicId: "f" });
    await create(owner, "f-gone", { folderPublicId: "f" });
    await create(owner, "shared-gone");
    await share(
      owner,
      other,
      { targetType: "strategy", targetPublicId: "shared-gone" },
      "shared-link",
    );
    for (const publicId of ["root-gone", "f-gone", "shared-gone"]) {
      await trash(t, owner, publicId);
    }

    expect(publicIds(await owner.query(ref.listForFolder, {}))).toEqual(["root-live"]);
    expect(
      publicIds(await owner.query(ref.listForFolder, { scope: "all" })),
    ).toEqual(["root-live"]);
    expect(
      publicIds(await owner.query(ref.listForFolder, { folderPublicId: "f" })),
    ).toEqual(["f-live"]);
    expect(await other.query(ref.listSharedWithMe, {})).toEqual([]);
    expect(await other.query(ref.listForFolder, { scope: "shared" })).toEqual([]);
    const inventory = await owner.query(ref.listInventory, {});
    expect(publicIds(inventory.strategies)).toEqual(["f-live", "root-live"]);
    const tree = await owner.query(ref.listTree, {});
    expect(tree).toMatchObject([{ publicId: "f", strategyCount: 1 }]);
  });

  test("reads, writes and content versions refuse it", async () => {
    const { t, owner } = await harness();
    await create(owner, "s");
    await trash(t, owner, "s");
    const refused: (() => Promise<unknown>)[] = [
      () => owner.query(ref.getHeader, { strategyPublicId: "s" }),
      () => owner.query(ref.getShell, { ...protocol, strategyPublicId: "s" }),
      () =>
        owner.query(ref.getFullSnapshot, { ...protocol, strategyPublicId: "s" }),
      () =>
        owner.mutation(ref.update, {
          ...protocol,
          strategyPublicId: "s",
          expectedRevision: 0,
          name: "Renamed",
        }),
      () =>
        owner.mutation(ref.move, {
          ...protocol,
          strategyPublicId: "s",
          expectedRevision: 0,
        }),
      () => addAgent(owner, "s", "late-agent"),
      () =>
        owner.mutation(ref.duplicate, {
          ...protocol,
          sourceStrategyPublicId: "s",
          publicId: "s-copy",
          name: "Copy",
        }),
    ];
    for (const read of refused) {
      await expectCode(read(), "NOT_FOUND");
    }
    expect(
      await owner.query(ref.listContentVersions, {
        ...protocol,
        strategyPublicIds: ["s"],
      }),
    ).toEqual([{ strategyPublicId: "s", status: "gone" }]);
  });

  test("share links and invites to it stop working, and work again once it is restored", async () => {
    const { t, owner, other } = await harness();
    const third = t.withIdentity(identity("third"));
    await third.mutation(ref.ensureCurrentUser, protocol);
    await create(owner, "s");
    await owner.mutation(ref.createShare, {
      ...protocol,
      targetType: "strategy",
      targetPublicId: "s",
      token: "s-link",
      role: "viewer",
    });
    await owner.mutation(ref.createInvite, {
      ...protocol,
      strategyPublicId: "s",
      token: "s-invite",
      role: "editor",
    });
    await trash(t, owner, "s");

    await expectCode(t.query(ref.resolveShare, { token: "s-link" }), "NOT_FOUND");
    await expectCode(other.query(ref.previewShare, { token: "s-link" }), "NOT_FOUND");
    await expectCode(
      other.mutation(ref.redeemShare, { ...protocol, token: "s-link" }),
      "NOT_FOUND",
    );
    expect(await other.query(ref.getInvite, { token: "s-invite" })).toBeNull();
    await expectCode(
      third.mutation(ref.redeemInvite, { ...protocol, token: "s-invite" }),
      "NOT_FOUND",
    );
    expect(
      await t.run(async (ctx) => ctx.db.query("strategyCollaborators").collect()),
    ).toEqual([]);

    await restore(owner, "s");
    await expect(t.query(ref.resolveShare, { token: "s-link" })).resolves.toMatchObject({
      targetType: "strategy",
      strategyPublicId: "s",
    });
    await expect(
      other.mutation(ref.redeemShare, { ...protocol, token: "s-link" }),
    ).resolves.toMatchObject({ ok: true, strategyPublicId: "s" });
    await expect(other.query(ref.getInvite, { token: "s-invite" })).resolves.toMatchObject({
      strategyPublicId: "s",
    });
    await expect(
      third.mutation(ref.redeemInvite, { ...protocol, token: "s-invite" }),
    ).resolves.toMatchObject({ ok: true, strategyPublicId: "s" });
  });
});

describe("Community and a strategy in the trash", () => {
  test("it can't be posted, a post's source in the trash is gone, and a trashed copy is no longer listed", async () => {
    const { t, owner, other } = await harness();
    await create(owner, "source");
    await create(owner, "kept");
    const posted = await owner.mutation(ref.publish, {
      ...protocol,
      strategyPublicId: "source",
      postPublicId: "post-1",
      title: "A post",
    });
    await other.mutation(ref.copyPost, {
      ...protocol,
      postPublicId: posted.postPublicId,
      publicId: "copy-1",
    });
    expect(await other.query(ref.listMyCopies, {})).toEqual([
      { strategyPublicId: "copy-1", postPublicId: "post-1" },
    ]);
    expect(await owner.query(ref.getSourceChanged, { postPublicId: "post-1" })).toEqual({
      sourceExists: true,
      changed: false,
    });

    await trash(t, owner, "source");
    await trash(t, other, "copy-1");

    expect(
      (await owner.query(ref.listPostable, {})).map(
        (item: { strategyPublicId: string }) => item.strategyPublicId,
      ),
    ).toEqual(["kept"]);
    expect(await owner.query(ref.getSourceChanged, { postPublicId: "post-1" })).toEqual({
      sourceExists: false,
      changed: false,
    });
    await expectCode(
      owner.mutation(ref.updatePost, {
        ...protocol,
        postPublicId: "post-1",
        refresh: true,
      }),
      "NOT_FOUND",
    );
    await expectCode(
      owner.mutation(ref.publish, {
        ...protocol,
        strategyPublicId: "source",
        postPublicId: "post-2",
        title: "Again",
      }),
      "NOT_FOUND",
    );
    expect(await other.query(ref.listMyCopies, {})).toEqual([]);
    await expectCode(
      other.mutation(ref.copyPost, {
        ...protocol,
        postPublicId: "post-1",
        publicId: "copy-1",
      }),
      "CONFLICT",
    );
    await settle(t);
  });
});

describe("an id in the trash is not reused", () => {
  test("create and duplicate retries naming it are refused instead of answering reused", async () => {
    const { t, owner } = await harness();
    await create(owner, "s");
    await create(owner, "source");
    await owner.mutation(ref.duplicate, {
      ...protocol,
      sourceStrategyPublicId: "source",
      publicId: "dup",
      name: "Copy",
    });
    await trash(t, owner, "s");
    await trash(t, owner, "dup");

    await expectCode(create(owner, "s"), "CONFLICT");
    await expectCode(
      owner.mutation(ref.createPlain, {
        ...protocol,
        publicId: "s",
        name: "Again",
        mapData: "ascent",
      }),
      "CONFLICT",
    );
    await expectCode(
      owner.mutation(ref.duplicate, {
        ...protocol,
        sourceStrategyPublicId: "source",
        publicId: "dup",
        name: "Copy",
      }),
      "CONFLICT",
    );
    expect((await row(t, "s"))!.deletedAt).toBe(start);
  });

  test("once purged, the id can be made again", async () => {
    const { t, owner } = await harness();
    await create(owner, "s");
    await trash(t, owner, "s");
    await purgeFromTrash(t, "s");
    await expect(create(owner, "s")).resolves.toEqual({ ok: true });
    await settle(t);
  });
});

describe("restoring a strategy", () => {
  test("brings it back where it was, at the revision and updatedAt it had, sharing and all", async () => {
    const { t, owner, other } = await harness();
    await folder(owner, "f");
    await create(owner, "s", { folderPublicId: "f" });
    await addAgent(owner, "s", "s-agent");
    await share(owner, other, { targetType: "strategy", targetPublicId: "s" }, "s-link");
    const before = (await row(t, "s"))!;
    const snapshot = await owner.query(ref.getFullSnapshot, {
      ...protocol,
      strategyPublicId: "s",
    });
    const version = await owner.query(ref.listContentVersions, {
      ...protocol,
      strategyPublicIds: ["s"],
    });
    vi.setSystemTime(start + 60_000);
    await trash(t, owner, "s");
    vi.setSystemTime(start + 120_000);

    await expect(restore(owner, "s")).resolves.toEqual({
      ok: true,
      folderPublicId: "f",
    });

    const after = (await row(t, "s"))!;
    expect(after.revision).toBe(before.revision);
    expect(after.updatedAt).toBe(before.updatedAt);
    expect(after.folderId).toBe(before.folderId);
    expect(after.deletedAt).toBeUndefined();
    expect(after.deletedBy).toBeUndefined();
    expect(
      await owner.query(ref.getFullSnapshot, { ...protocol, strategyPublicId: "s" }),
    ).toEqual(snapshot);
    expect(
      await owner.query(ref.listContentVersions, {
        ...protocol,
        strategyPublicIds: ["s"],
      }),
    ).toEqual(version);
    expect(
      publicIds(await owner.query(ref.listForFolder, { folderPublicId: "f" })),
    ).toEqual(["s"]);
    expect(publicIds(await other.query(ref.listSharedWithMe, {}))).toEqual(["s"]);
    expect(await owner.query(ref.listTrashed, {})).toEqual([]);
  });

  test("again changes nothing and says reused", async () => {
    const { t, owner } = await harness();
    await folder(owner, "f");
    await create(owner, "s", { folderPublicId: "f" });
    await create(owner, "live");
    await trash(t, owner, "s");
    await restore(owner, "s");
    const restored = await row(t, "s");
    await expect(restore(owner, "s")).resolves.toEqual({
      ok: true,
      reused: true,
      folderPublicId: "f",
    });
    await expect(restore(owner, "live")).resolves.toEqual({
      ok: true,
      reused: true,
      folderPublicId: null,
    });
    expect(await row(t, "s")).toEqual(restored);
  });

  test("whose folder was deleted meanwhile puts it at the top level", async () => {
    const { t, owner } = await harness();
    await folder(owner, "f");
    await create(owner, "s", { folderPublicId: "f" });
    await trash(t, owner, "s");
    await owner.mutation(ref.deleteFolder, { ...protocol, folderPublicId: "f" });

    expect((await row(t, "s"))!.folderId).toBeUndefined();
    expect(await owner.query(ref.listTrashed, {})).toMatchObject([
      { publicId: "s", folderPublicId: null, folderName: null },
    ]);
    await expect(restore(owner, "s")).resolves.toEqual({
      ok: true,
      folderPublicId: null,
    });
    expect(publicIds(await owner.query(ref.listForFolder, {}))).toEqual(["s"]);
  });

  test("whose folder row is missing clears the folder", async () => {
    const { t, owner } = await harness();
    await folder(owner, "f");
    await create(owner, "s", { folderPublicId: "f" });
    await trash(t, owner, "s");
    await t.run(async (ctx) => {
      const gone = await ctx.db
        .query("folders")
        .withIndex("by_publicId", (q) => q.eq("publicId", "f"))
        .first();
      await ctx.db.delete(gone!._id);
    });
    await expect(restore(owner, "s")).resolves.toEqual({
      ok: true,
      folderPublicId: null,
    });
    expect((await row(t, "s"))!.folderId).toBeUndefined();
    expect(publicIds(await owner.query(ref.listForFolder, {}))).toEqual(["s"]);
  });

  test("is the owner's alone, and a missing strategy is not found", async () => {
    const { t, owner, other } = await harness();
    await create(owner, "s");
    await share(owner, other, { targetType: "strategy", targetPublicId: "s" }, "s-link");
    await trash(t, owner, "s");
    await expectCode(restore(other, "s"), "FORBIDDEN");
    await expectCode(restore(owner, "missing"), "NOT_FOUND");
    expect((await row(t, "s"))!.deletedAt).toBe(start);
  });

  test("a folder with only trashed strategies in it can be deleted", async () => {
    const { t, owner } = await harness();
    await folder(owner, "f");
    await create(owner, "s", { folderPublicId: "f" });
    await create(owner, "moving", { folderPublicId: "f", unfinishedMove: true });
    await expectCode(
      owner.mutation(ref.deleteFolder, { ...protocol, folderPublicId: "f" }),
      "INVALID_OP",
    );
    await trash(t, owner, "s");
    await expect(
      owner.mutation(ref.deleteFolder, { ...protocol, folderPublicId: "f" }),
    ).resolves.toEqual({ ok: true });
    expect((await row(t, "s"))!.folderId).toBeUndefined();
    expect((await row(t, "moving"))!.folderId).toBeUndefined();
  });
});

describe("the trash keeps a strategy for TRASH_RETENTION_MS", () => {
  test("restore works until the last millisecond, while the purge leaves it", async () => {
    const { t, owner } = await harness();
    await create(owner, "s");
    await trash(t, owner, "s");
    vi.setSystemTime(start + TRASH_RETENTION_MS - 1);
    await t.mutation(purgeTrashedStrategies, {});
    await settle(t);
    expect(await row(t, "s")).not.toBeNull();
    await expect(restore(owner, "s")).resolves.toEqual({
      ok: true,
      folderPublicId: null,
    });
  });

  test("at the cutoff, restore refuses and the purge deletes it for good", async () => {
    const { t, owner } = await harness();
    await create(owner, "s");
    await trash(t, owner, "s");
    vi.setSystemTime(start + TRASH_RETENTION_MS);
    await expectCode(restore(owner, "s"), "NOT_FOUND");
    expect(await owner.query(ref.listTrashed, {})).toMatchObject([
      { publicId: "s", restorableUntil: start + TRASH_RETENTION_MS },
    ]);
    await t.mutation(purgeTrashedStrategies, {});
    await settle(t);
    expect(await row(t, "s")).toBeNull();
    await expectCode(restore(owner, "s"), "NOT_FOUND");
    expect(await owner.query(ref.listTrashed, {})).toEqual([]);
  });

  test("past the cutoff, the purge takes every due strategy and leaves the young and the live", async () => {
    const { t, owner } = await harness();
    await create(owner, "old-1");
    await create(owner, "old-2");
    await create(owner, "young");
    await create(owner, "live");
    await trash(t, owner, "old-1");
    await trash(t, owner, "old-2");
    vi.setSystemTime(start + 1_000);
    await trash(t, owner, "young");
    vi.setSystemTime(start + TRASH_RETENTION_MS + 1);
    await expectCode(restore(owner, "old-1"), "NOT_FOUND");
    await t.mutation(purgeTrashedStrategies, {});
    await settle(t);
    expect(await row(t, "old-1")).toBeNull();
    expect(await row(t, "old-2")).toBeNull();
    expect(await row(t, "young")).not.toBeNull();
    expect(await row(t, "live")).not.toBeNull();
  });

  test("the purge removes its pages, content, sharing and summary", async () => {
    const { t, owner, other } = await harness();
    await create(owner, "s");
    await addAgent(owner, "s", "s-agent");
    await share(owner, other, { targetType: "strategy", targetPublicId: "s" }, "s-link");
    await trash(t, owner, "s");
    vi.setSystemTime(start + TRASH_RETENTION_MS);
    await t.mutation(purgeTrashedStrategies, {});
    await settle(t);
    const left = await t.run(async (ctx) => ({
      strategies: (await ctx.db.query("strategies").collect()).length,
      pages: (await ctx.db.query("pages").collect()).length,
      pageContents: (await ctx.db.query("pageContents").collect()).length,
      elements: (await ctx.db.query("elements").collect()).length,
      collaborators: (await ctx.db.query("strategyCollaborators").collect()).length,
      shareLinks: (await ctx.db.query("shareLinks").collect()).length,
      summaries: (await ctx.db.query("strategyAgentSummaries").collect()).length,
    }));
    expect(left).toEqual({
      strategies: 0,
      pages: 0,
      pageContents: 0,
      elements: 0,
      collaborators: 0,
      shareLinks: 0,
      summaries: 0,
    });
  });

  test("the purge takes a big strategy a bounded batch per run, then moves on to the next", async () => {
    const { t, owner } = await harness();
    await create(owner, "big");
    await create(owner, "next");
    await t.run(async (ctx) => {
      const big = (await ctx.db
        .query("strategies")
        .withIndex("by_publicId", (q) => q.eq("publicId", "big"))
        .first())!;
      const otherUser = (await ctx.db.query("users").collect()).find(
        (user) => user.externalId === "strategy-trash|other",
      )!;
      for (let index = 1; index <= 120; index++) {
        const pageId = await ctx.db.insert("pages", {
          publicId: `big-p${index + 1}`,
          strategyId: big._id,
          name: `Page ${index + 1}`,
          sortIndex: index,
          isAttack: true,
          revision: 0,
          createdAt: start,
          updatedAt: start,
        });
        await ctx.db.insert("pageContents", {
          pageId,
          revision: 0,
          createdAt: start,
          updatedAt: start,
        });
      }
      for (let index = 0; index < 450; index++) {
        await ctx.db.insert("strategyCollaborators", {
          strategyId: big._id,
          userId: otherUser._id,
          role: "viewer",
          createdAt: start,
          updatedAt: start,
        });
      }
    });
    await trash(t, owner, "big");
    vi.setSystemTime(start + 1_000);
    await trash(t, owner, "next");
    vi.setSystemTime(start + 1_000 + TRASH_RETENTION_MS);
    const counts = () =>
      t.run(async (ctx) => ({
        pages: (await ctx.db.query("pages").collect()).length,
        pageContents: (await ctx.db.query("pageContents").collect()).length,
        collaborators: (await ctx.db.query("strategyCollaborators").collect()).length,
      }));
    const before = await counts();
    expect(before).toEqual({ pages: 122, pageContents: 122, collaborators: 450 });

    await t.mutation(purgeTrashedStrategies, {});
    expect(await counts()).toEqual({
      pages: 72,
      pageContents: 72,
      collaborators: 450,
    });
    expect(await row(t, "big")).not.toBeNull();

    await settle(t);
    expect(await row(t, "big")).toBeNull();
    expect(await row(t, "next")).toBeNull();
    expect(await counts()).toEqual({ pages: 0, pageContents: 0, collaborators: 0 });
  });
});

describe("images of a strategy in the trash", () => {
  test("stay while it is in the trash and go once it is purged", async () => {
    const fetchMock = vi.fn(
      async (_input: RequestInfo | URL, _init?: RequestInit) =>
        new Response(null, { status: 204 }),
    );
    vi.stubGlobal("fetch", fetchMock);
    const { t, owner } = await harness();
    await create(owner, "s");
    await t.run(async (ctx) => {
      const strategy = await ctx.db
        .query("strategies")
        .withIndex("by_publicId", (q) => q.eq("publicId", "s"))
        .first();
      await ctx.db.insert("imageAssets", {
        publicId: "s-image",
        provider: "r2",
        strategyId: strategy!._id,
        objectKey: "s/image.png",
        uploadStatus: "active",
        createdAt: Date.now(),
        updatedAt: Date.now(),
      });
    });
    const assets = () => t.run(async (ctx) => ctx.db.query("imageAssets").collect());

    await trash(t, owner, "s");
    await settle(t);
    expect(await assets()).toMatchObject([{ uploadStatus: "active" }]);
    expect(fetchMock).not.toHaveBeenCalled();

    await restore(owner, "s");
    await trash(t, owner, "s");
    vi.setSystemTime(start + TRASH_RETENTION_MS);
    await t.mutation(purgeTrashedStrategies, {});
    await settle(t);
    expect(await assets()).toEqual([]);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(String(fetchMock.mock.calls[0]?.[0])).toContain("s/image.png");
  });
});

describe("strategies:listTrashed", () => {
  test("lists the caller's own trash, most recently deleted first, with where each was and who deleted it", async () => {
    const { t, owner, other } = await harness();
    await folder(owner, "f");
    await create(owner, "first");
    await create(owner, "second", { folderPublicId: "f" });
    await create(owner, "live");
    await create(other, "theirs");
    await trash(t, owner, "first");
    vi.setSystemTime(start + 1_000);
    await trash(t, owner, "second");
    await trash(t, other, "theirs");

    expect(await owner.query(ref.listTrashed, {})).toEqual([
      {
        publicId: "second",
        name: "Strategy second",
        mapData: "ascent",
        folderPublicId: "f",
        folderName: "Folder f",
        deletedAt: start + 1_000,
        restorableUntil: start + 1_000 + TRASH_RETENTION_MS,
        deletedBy: "you",
      },
      {
        publicId: "first",
        name: "Strategy first",
        mapData: "ascent",
        folderPublicId: null,
        folderName: null,
        deletedAt: start,
        restorableUntil: start + TRASH_RETENTION_MS,
        deletedBy: "you",
      },
    ]);
    expect(publicIds(await other.query(ref.listTrashed, {}))).toEqual(["theirs"]);
  });

  test("for a folder, lists the trash of that folder and every folder below it", async () => {
    const { t, owner } = await harness();
    await folder(owner, "top");
    await folder(owner, "mid", "top");
    await folder(owner, "deep", "mid");
    await folder(owner, "beside");
    await create(owner, "in-top", { folderPublicId: "top" });
    await create(owner, "in-mid", { folderPublicId: "mid" });
    await create(owner, "in-deep", { folderPublicId: "deep" });
    await create(owner, "in-beside", { folderPublicId: "beside" });
    await create(owner, "at-root");
    await create(owner, "live-deep", { folderPublicId: "deep" });
    let when = start;
    for (const publicId of ["in-deep", "in-top", "in-mid", "in-beside", "at-root"]) {
      vi.setSystemTime((when += 1_000));
      await trash(t, owner, publicId);
    }

    const listed = (folderPublicId: string) =>
      owner
        .query(ref.listTrashed, { folderPublicId })
        .then((list: { publicId: string }[]) => list.map((item) => item.publicId));
    expect(await listed("top")).toEqual(["in-mid", "in-top", "in-deep"]);
    expect(await listed("mid")).toEqual(["in-mid", "in-deep"]);
    expect(await listed("deep")).toEqual(["in-deep"]);
    expect(await listed("beside")).toEqual(["in-beside"]);
    expect(
      (await owner.query(ref.listTrashed, { folderPublicId: "top" }))[2],
    ).toMatchObject({ folderPublicId: "deep", folderName: "Folder deep" });
  });

  test("for a shared folder, an editor sees its trash with the owner's name; a viewer is refused", async () => {
    const { t, owner, other } = await harness();
    const viewer = t.withIdentity(identity("viewer"));
    const unnamed = t.withIdentity(identity("unnamed", UNKNOWN_DISPLAY_NAME));
    await viewer.mutation(ref.ensureCurrentUser, protocol);
    await unnamed.mutation(ref.ensureCurrentUser, protocol);
    await folder(owner, "f");
    await create(owner, "s", { folderPublicId: "f" });
    await share(owner, other, { targetType: "folder", targetPublicId: "f" }, "f-edit");
    await share(
      owner,
      viewer,
      { targetType: "folder", targetPublicId: "f" },
      "f-view",
      "viewer",
    );
    await trash(t, owner, "s");

    expect(await other.query(ref.listTrashed, { folderPublicId: "f" })).toMatchObject([
      { publicId: "s", deletedBy: { name: "Owner" } },
    ]);
    expect(await other.query(ref.listTrashed, {})).toEqual([]);
    await expectCode(viewer.query(ref.listTrashed, { folderPublicId: "f" }), "FORBIDDEN");
    await expectCode(unnamed.query(ref.listTrashed, { folderPublicId: "f" }), "FORBIDDEN");
    await expectCode(owner.query(ref.listTrashed, { folderPublicId: "missing" }), "NOT_FOUND");

    await t.run(async (ctx) => {
      const ownerUser = (await ctx.db.query("users").collect()).find(
        (user) => user.externalId === "strategy-trash|owner",
      )!;
      await ctx.db.patch(ownerUser._id, { displayName: UNKNOWN_DISPLAY_NAME });
    });
    expect(await other.query(ref.listTrashed, { folderPublicId: "f" })).toMatchObject([
      { publicId: "s", deletedBy: "unknown" },
    ]);
  });
});
