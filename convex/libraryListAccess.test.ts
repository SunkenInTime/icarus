import {
  convexTest,
  type TestConvexForDataModel,
  type TestConvexForDataModelAndIdentity,
} from "convex-test";
import { makeFunctionReference } from "convex/server";
import { describe, expect, test } from "vitest";
import type { DataModel, Id } from "./_generated/dataModel";
import { CURRENT_CLOUD_PROTOCOL_VERSION } from "./lib/cloudProtocol";
import schema from "./schema";
import { modules } from "./test.setup";

const ensureCurrentUser = makeFunctionReference<"mutation">(
  "users:ensureCurrentUser",
);
const listFolderTree = makeFunctionReference<"query">("folders:listTree");
const listStrategies = makeFunctionReference<"query">(
  "strategies:listForFolder",
);
const listSharedWithMe = makeFunctionReference<"query">(
  "strategies:listSharedWithMe",
);
const getHeader = makeFunctionReference<"query">("strategies:getHeader");

type Harness = TestConvexForDataModel<DataModel>;
type RootHarness = TestConvexForDataModelAndIdentity<DataModel>;

function identity(subject: "a" | "b" | "c") {
  return {
    issuer: "https://library-list-access.test",
    subject,
    tokenIdentifier: `library-list-access|${subject}`,
    name: `User ${subject.toUpperCase()}`,
  };
}

async function createHarness(): Promise<{
  t: RootHarness;
  a: Harness;
  b: Harness;
  c: Harness;
}> {
  const t = convexTest(schema, modules);
  const a = t.withIdentity(identity("a"));
  const b = t.withIdentity(identity("b"));
  const c = t.withIdentity(identity("c"));
  for (const user of [a, b, c]) {
    await user.mutation(ensureCurrentUser, {
      clientProtocolVersion: CURRENT_CLOUD_PROTOCOL_VERSION,
    });
  }
  return { t, a, b, c };
}

type Rows = {
  user(subject: "a" | "b" | "c"): Promise<Id<"users">>;
  folder(
    publicId: string,
    owner: Id<"users">,
    parent?: Id<"folders">,
  ): Promise<Id<"folders">>;
  strategy(
    publicId: string,
    owner: Id<"users">,
    folder?: Id<"folders">,
  ): Promise<Id<"strategies">>;
  shareFolder(
    folder: Id<"folders">,
    user: Id<"users">,
    role: "viewer" | "editor",
  ): Promise<Id<"folderCollaborators">>;
  shareStrategy(
    strategy: Id<"strategies">,
    user: Id<"users">,
    role: "viewer" | "editor",
  ): Promise<Id<"strategyCollaborators">>;
};

function rows(t: RootHarness): Rows {
  return {
    user: (subject) =>
      t.run(async (ctx) => {
        const user = await ctx.db
          .query("users")
          .withIndex("by_externalId", (q) =>
            q.eq("externalId", identity(subject).tokenIdentifier),
          )
          .unique();
        return user!._id;
      }),
    folder: (publicId, owner, parent) =>
      t.run((ctx) =>
        ctx.db.insert("folders", {
          publicId,
          ownerId: owner,
          name: publicId,
          ...(parent === undefined ? {} : { parentFolderId: parent }),
          createdAt: 1,
          updatedAt: 1,
        }),
      ),
    strategy: (publicId, owner, folder) =>
      t.run((ctx) =>
        ctx.db.insert("strategies", {
          publicId,
          ownerId: owner,
          ...(folder === undefined ? {} : { folderId: folder }),
          name: publicId,
          mapData: "ascent",
          revision: 0,
          createdAt: 1,
          updatedAt: 1,
        }),
      ),
    shareFolder: (folder, user, role) =>
      t.run((ctx) =>
        ctx.db.insert("folderCollaborators", {
          folderId: folder,
          userId: user,
          role,
          createdAt: 1,
          updatedAt: 1,
        }),
      ),
    shareStrategy: (strategy, user, role) =>
      t.run((ctx) =>
        ctx.db.insert("strategyCollaborators", {
          strategyId: strategy,
          userId: user,
          role,
          createdAt: 1,
          updatedAt: 1,
        }),
      ),
  };
}

const rolesOf = (listed: Array<{ publicId: string; role: string }>) =>
  listed.map(({ publicId, role }) => [publicId, role]);

describe("library lists list each strategy only where its reader holds a role", () => {
  test("a folder share revoked mid-session closes the folder and everything in it", async () => {
    const { t, b } = await createHarness();
    const db = rows(t);
    const [aId, bId] = [await db.user("a"), await db.user("b")];
    const folder = await db.folder("team", aId);
    await db.strategy("team-exec", aId, folder);
    const share = await db.shareFolder(folder, bId, "editor");

    expect(
      rolesOf(await b.query(listStrategies, { folderPublicId: "team", scope: "shared" })),
    ).toEqual([["team-exec", "editor"]]);

    await t.run((ctx) => ctx.db.delete(share));

    await expect(
      b.query(listStrategies, { folderPublicId: "team", scope: "shared" }),
    ).rejects.toThrow("Forbidden");
    await expect(b.query(listFolderTree, { scope: "shared" })).resolves.toEqual([]);
    await expect(b.query(listSharedWithMe, {})).resolves.toEqual([]);
    await expect(
      b.query(getHeader, { strategyPublicId: "team-exec" }),
    ).rejects.toThrow("Forbidden");
  });

  test("a strategy moved out of a shared folder leaves it, and lists at the top of Shared only when shared on its own", async () => {
    const { t, b } = await createHarness();
    const db = rows(t);
    const [aId, bId] = [await db.user("a"), await db.user("b")];
    const shared = await db.folder("shared", aId);
    const privateFolder = await db.folder("private", aId);
    const leaving = await db.strategy("leaving", aId, shared);
    const sharedAlone = await db.strategy("shared-alone", aId, shared);
    await db.shareFolder(shared, bId, "viewer");
    await db.shareStrategy(sharedAlone, bId, "editor");

    expect(
      rolesOf(await b.query(listStrategies, { folderPublicId: "shared", scope: "shared" })),
    ).toEqual([["leaving", "viewer"], ["shared-alone", "editor"]]);
    await expect(b.query(listSharedWithMe, {})).resolves.toEqual([]);

    await t.run(async (ctx) => {
      await ctx.db.patch(leaving, { folderId: privateFolder });
      await ctx.db.patch(sharedAlone, { folderId: privateFolder });
    });

    await expect(
      b.query(listStrategies, { folderPublicId: "shared", scope: "shared" }),
    ).resolves.toEqual([]);
    await expect(
      b.query(listStrategies, { folderPublicId: "private", scope: "shared" }),
    ).rejects.toThrow("Forbidden");
    expect(rolesOf(await b.query(listSharedWithMe, {}))).toEqual([
      ["shared-alone", "editor"],
    ]);
    expect(rolesOf(await b.query(listStrategies, { scope: "all" }))).toEqual([
      ["shared-alone", "editor"],
    ]);
    await expect(
      b.query(getHeader, { strategyPublicId: "leaving" }),
    ).rejects.toThrow("Forbidden");
  });

  test("a strategy shared on its own below its folder's role lists in the folder at the folder's role", async () => {
    const { t, b } = await createHarness();
    const db = rows(t);
    const [aId, bId] = [await db.user("a"), await db.user("b")];
    const folder = await db.folder("team", aId);
    const strategy = await db.strategy("exec", aId, folder);
    await db.shareFolder(folder, bId, "editor");
    await db.shareStrategy(strategy, bId, "viewer");

    expect(
      rolesOf(await b.query(listStrategies, { folderPublicId: "team", scope: "shared" })),
    ).toEqual([["exec", "editor"]]);
    await expect(b.query(listSharedWithMe, {})).resolves.toEqual([]);
    expect(
      (await b.query(getHeader, { strategyPublicId: "exec" })).role,
    ).toBe("editor");
  });

  test("a folder shared at two levels gives each folder and strategy the higher role above it", async () => {
    const { t, b } = await createHarness();
    const db = rows(t);
    const [aId, bId] = [await db.user("a"), await db.user("b")];
    const outer = await db.folder("outer", aId);
    const inner = await db.folder("inner", aId, outer);
    const innermost = await db.folder("innermost", aId, inner);
    await db.strategy("in-outer", aId, outer);
    await db.strategy("in-inner", aId, inner);
    await db.strategy("in-innermost", aId, innermost);
    await db.shareFolder(outer, bId, "viewer");
    await db.shareFolder(inner, bId, "editor");

    expect(rolesOf(await b.query(listFolderTree, { scope: "shared" }))).toEqual([
      ["outer", "viewer"],
      ["inner", "editor"],
      ["innermost", "editor"],
    ]);
    for (const [folderPublicId, expected] of [
      ["outer", [["in-outer", "viewer"]]],
      ["inner", [["in-inner", "editor"]]],
      ["innermost", [["in-innermost", "editor"]]],
    ] as const) {
      expect(
        rolesOf(await b.query(listStrategies, { folderPublicId, scope: "shared" })),
      ).toEqual(expected);
    }
  });

  test("a folder whose parent was deleted still lists for its owner and for whoever it is shared with", async () => {
    const { t, a, b, c } = await createHarness();
    const db = rows(t);
    const [aId, bId, cId] = [await db.user("a"), await db.user("b"), await db.user("c")];
    const parent = await db.folder("parent", aId);
    const orphan = await db.folder("orphan", aId, parent);
    await db.strategy("in-orphan", aId, orphan);
    await db.shareFolder(parent, cId, "editor");
    await db.shareFolder(orphan, bId, "viewer");
    await t.run((ctx) => ctx.db.delete(parent));

    expect(rolesOf(await a.query(listFolderTree, { scope: "owned" }))).toEqual([
      ["orphan", "owner"],
    ]);
    expect(
      rolesOf(await a.query(listStrategies, { folderPublicId: "orphan" })),
    ).toEqual([["in-orphan", "owner"]]);
    expect(
      rolesOf(await b.query(listStrategies, { folderPublicId: "orphan", scope: "shared" })),
    ).toEqual([["in-orphan", "viewer"]]);
    await expect(
      c.query(listStrategies, { folderPublicId: "orphan", scope: "shared" }),
    ).rejects.toThrow("Forbidden");
    await expect(c.query(listFolderTree, { scope: "shared" })).resolves.toEqual([]);
  });

  test("a strategy a move has not finished lists nowhere, even through a share", async () => {
    const { t, a, b } = await createHarness();
    const db = rows(t);
    const [aId, bId] = [await db.user("a"), await db.user("b")];
    const folder = await db.folder("team", aId);
    const moving = await db.strategy("moving", aId, folder);
    const movingTop = await db.strategy("moving-top", aId);
    await db.shareFolder(folder, bId, "editor");
    await db.shareStrategy(movingTop, bId, "editor");
    await t.run(async (ctx) => {
      await ctx.db.patch(moving, { unfinishedMove: true });
      await ctx.db.patch(movingTop, { unfinishedMove: true });
    });

    await expect(
      a.query(listStrategies, { folderPublicId: "team" }),
    ).resolves.toEqual([]);
    await expect(a.query(listStrategies, { scope: "all" })).resolves.toEqual([]);
    await expect(
      b.query(listStrategies, { folderPublicId: "team", scope: "shared" }),
    ).resolves.toEqual([]);
    await expect(b.query(listSharedWithMe, {})).resolves.toEqual([]);
  });

  test("an owner's own folder inside someone else's shared folder is theirs to own", async () => {
    const { t, b } = await createHarness();
    const db = rows(t);
    const [aId, bId] = [await db.user("a"), await db.user("b")];
    const outer = await db.folder("outer", aId);
    const own = await db.folder("own", bId, outer);
    await db.strategy("b-own", bId, own);
    await db.strategy("a-in-b", aId, own);
    await db.shareFolder(outer, bId, "viewer");

    expect(rolesOf(await b.query(listFolderTree, { scope: "all" }))).toEqual([
      ["own", "owner"],
      ["outer", "viewer"],
    ]);
    expect(
      rolesOf(await b.query(listStrategies, { folderPublicId: "own", scope: "all" })),
    ).toEqual([["b-own", "owner"], ["a-in-b", "owner"]]);
    expect((await b.query(getHeader, { strategyPublicId: "a-in-b" })).role).toBe(
      "owner",
    );
  });
});
