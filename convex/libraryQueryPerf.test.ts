import { describe, expect, it } from "vitest";
import { convexTest } from "convex-test";
import { getConvexSize } from "convex/values";
import type { Id } from "./_generated/dataModel";
import schema from "./schema";
import { modules } from "./test.setup";
import * as foldersApi from "./folders";
import * as strategiesApi from "./strategies";
import * as pageApi from "./page";
import * as communityApi from "./community";
import { CURRENT_CLOUD_PROTOCOL_VERSION } from "./lib/cloudProtocol";

type ReadStats = {
  getCalls: number;
  queryCalls: number;
  bytesRead: number;
  waves: number;
};

/**
 * Wraps ctx.db to count exact DB operations (db.get, db.query terminals,
 * Convex document bytes read, and sequential await waves). Every DB call
 * kicked off in the same Promise.all turn shares a wave; a call that starts
 * only after a previous DB call resolved starts a new wave.
 */
function instrumentDb<Ctx extends { db: any }>(ctx: Ctx) {
  let getCalls = 0;
  let queryCalls = 0;
  let bytesRead = 0;
  let waves = 0;
  let completedSinceWaveStart = true;

  const noteCallStart = () => {
    if (completedSinceWaveStart) {
      waves += 1;
      completedSinceWaveStart = false;
    }
  };
  const noteCallEnd = <T>(doc: T): T => {
    completedSinceWaveStart = true;
    return doc;
  };
  const countDoc = <T>(doc: T): T => {
    if (doc !== null && doc !== undefined) {
      bytesRead += getConvexSize(doc as any);
    }
    return doc;
  };

  const wrapQuery = (query: any): any =>
    new Proxy(query, {
      get(target, prop) {
        const value = Reflect.get(target, prop, target);
        if (typeof value !== "function") return value;
        return (...args: unknown[]) => {
          if (prop === "first" || prop === "unique") {
            noteCallStart();
            queryCalls += 1;
            return value
              .apply(target, args)
              .then((doc: unknown) => noteCallEnd(countDoc(doc)));
          }
          if (prop === "take" || prop === "collect") {
            noteCallStart();
            queryCalls += 1;
            return value
              .apply(target, args)
              .then((docs: unknown[]) => noteCallEnd(docs.map(countDoc)));
          }
          if (prop === "paginate") {
            noteCallStart();
            queryCalls += 1;
            return value.apply(target, args).then((page: { page: unknown[] }) => {
              page.page.forEach(countDoc);
              return noteCallEnd(page);
            });
          }
          return wrapQuery(value.apply(target, args));
        };
      },
    });

  const db = new Proxy(ctx.db, {
    get(target, prop) {
      if (prop === "query") {
        return (table: string) => wrapQuery(target.query(table));
      }
      if (prop === "get") {
        return (id: any) => {
          noteCallStart();
          getCalls += 1;
          return target
            .get(id)
            .then((doc: unknown) => noteCallEnd(countDoc(doc)));
        };
      }
      const value = Reflect.get(target, prop, target);
      return typeof value === "function" ? value.bind(target) : value;
    },
  });

  return {
    ctx: { ...ctx, db } as Ctx,
    stats: (): ReadStats => ({ getCalls, queryCalls, bytesRead, waves }),
  };
}

describe("library query DB read & wave efficiency", () => {
  it("measures folders:listTree, strategies:listForFolder, page:getFrame, and community:listMyCopies", async () => {
    const t = convexTest(schema, modules);
    const ownerIdentity = {
      issuer: "https://perf.test",
      subject: "owner-1",
      tokenIdentifier: "perf|owner-1",
      name: "Owner",
    };
    const peerIdentity = {
      issuer: "https://perf.test",
      subject: "peer-1",
      tokenIdentifier: "perf|peer-1",
      name: "Peer",
    };

    const seeded = await t.run(async (ctx) => {
      const now = 1_700_000_000_000;
      const ownerId = await ctx.db.insert("users", {
        externalId: ownerIdentity.tokenIdentifier,
        displayName: "Owner",
        createdAt: now,
        updatedAt: now,
      });
      const peerId = await ctx.db.insert("users", {
        externalId: peerIdentity.tokenIdentifier,
        displayName: "Peer",
        createdAt: now,
        updatedAt: now,
      });

      // Build a 3-level nested folder tree for owner (20 folders) + 6 shared folders from peer.
      const ownedFolderIds: Id<"folders">[] = [];
      let deepOwnedFolderPublicId = "";
      let deepOwnedFolderId!: Id<"folders">;
      for (let r = 0; r < 4; r++) {
        const rootId = await ctx.db.insert("folders", {
          publicId: `own-root-${r}`,
          ownerId,
          name: `Root ${r}`,
          createdAt: now + r,
          updatedAt: now + r,
        });
        ownedFolderIds.push(rootId);
        for (let c = 0; c < 2; c++) {
          const midId = await ctx.db.insert("folders", {
            publicId: `own-mid-${r}-${c}`,
            ownerId,
            parentFolderId: rootId,
            name: `Mid ${r}-${c}`,
            createdAt: now + r * 10 + c,
            updatedAt: now + r * 10 + c,
          });
          ownedFolderIds.push(midId);
          const leafPublicId = `own-leaf-${r}-${c}`;
          const leafId = await ctx.db.insert("folders", {
            publicId: leafPublicId,
            ownerId,
            parentFolderId: midId,
            name: `Leaf ${r}-${c}`,
            createdAt: now + r * 100 + c,
            updatedAt: now + r * 100 + c,
          });
          ownedFolderIds.push(leafId);
          if (r === 0 && c === 0) {
            deepOwnedFolderPublicId = leafPublicId;
            deepOwnedFolderId = leafId;
          }
        }
      }

      // Shared folder tree from peer: 2 roots with 2 children each (6 folders).
      const sharedFolderIds: Id<"folders">[] = [];
      let sharedRootPublicId = "";
      for (let r = 0; r < 2; r++) {
        const rootPublicId = `peer-root-${r}`;
        const rootId = await ctx.db.insert("folders", {
          publicId: rootPublicId,
          ownerId: peerId,
          name: `Shared Root ${r}`,
          createdAt: now + 500 + r,
          updatedAt: now + 500 + r,
        });
        if (r === 0) sharedRootPublicId = rootPublicId;
        sharedFolderIds.push(rootId);
        await ctx.db.insert("folderCollaborators", {
          folderId: rootId,
          userId: ownerId,
          role: "editor",
          createdAt: now,
          updatedAt: now,
        });
        for (let c = 0; c < 2; c++) {
          const childId = await ctx.db.insert("folders", {
            publicId: `peer-child-${r}-${c}`,
            ownerId: peerId,
            parentFolderId: rootId,
            name: `Shared Child ${r}-${c}`,
            createdAt: now + 600 + r * 10 + c,
            updatedAt: now + 600 + r * 10 + c,
          });
          sharedFolderIds.push(childId);
        }
      }

      // Peer private folder (owner cannot open it -> shared strategy inside lists at top level).
      const peerPrivateFolderId = await ctx.db.insert("folders", {
        publicId: "peer-private",
        ownerId: peerId,
        name: "Private",
        createdAt: now + 700,
        updatedAt: now + 700,
      });

      const insertStrategy = async (opts: {
        publicId: string;
        owner: Id<"users">;
        folderId?: Id<"folders">;
        agents: string[];
      }) => {
        const strategyId = await ctx.db.insert("strategies", {
          publicId: opts.publicId,
          ownerId: opts.owner,
          folderId: opts.folderId,
          name: opts.publicId,
          mapData: "ascent",
          revision: 1,
          createdAt: now,
          updatedAt: now,
        });
        const pageId = await ctx.db.insert("pages", {
          publicId: `${opts.publicId}-p1`,
          strategyId,
          name: "Page 1",
          sortIndex: 0,
          isAttack: true,
          revision: 1,
          createdAt: now,
          updatedAt: now,
        });
        await ctx.db.insert("pageContents", {
          pageId,
          revision: 1,
          createdAt: now,
          updatedAt: now,
        });
        await ctx.db.insert("strategyAgentSummaries", {
          strategyId,
          agentTypes: opts.agents,
          updatedAt: now,
        });
        return { strategyId, pageId };
      };

      // 3 strategies in each owned folder + 30 extra in deepOwnedFolderId.
      let deepStratPublicId = "";
      let deepStratId!: Id<"strategies">;
      let deepPagePublicId = "";
      for (const [idx, fid] of ownedFolderIds.entries()) {
        for (let s = 0; s < 3; s++) {
          const pid = `own-s-${idx}-${s}`;
          await insertStrategy({
            publicId: pid,
            owner: ownerId,
            folderId: fid,
            agents: ["jett", "omen", "sova"],
          });
        }
      }
      for (let s = 0; s < 30; s++) {
        const pid = `deep-s-${s}`;
        const { strategyId } = await insertStrategy({
          publicId: pid,
          owner: ownerId,
          folderId: deepOwnedFolderId,
          agents: ["jett", "raze", "killjoy"],
        });
        if (s === 0) {
          deepStratPublicId = pid;
          deepStratId = strategyId;
          deepPagePublicId = `${pid}-p1`;
        }
      }
      // 15 root owned strategies
      for (let s = 0; s < 15; s++) {
        await insertStrategy({
          publicId: `root-s-${s}`,
          owner: ownerId,
          agents: ["omen", "viper"],
        });
      }
      // 3 strategies in each shared folder + 15 individually shared strategies in peer's private folder
      for (const [idx, fid] of sharedFolderIds.entries()) {
        for (let s = 0; s < 3; s++) {
          await insertStrategy({
            publicId: `shared-folder-s-${idx}-${s}`,
            owner: peerId,
            folderId: fid,
            agents: ["cypher", "breach"],
          });
        }
      }
      for (let s = 0; s < 15; s++) {
        const { strategyId } = await insertStrategy({
          publicId: `shared-top-s-${s}`,
          owner: peerId,
          folderId: peerPrivateFolderId,
          agents: ["fade", "kayO"],
        });
        await ctx.db.insert("strategyCollaborators", {
          strategyId,
          userId: ownerId,
          role: "viewer",
          createdAt: now,
          updatedAt: now,
        });
      }

      // 25 community posts + stars + 80 community copies referencing owned strategies
      const postIds: Id<"communityPosts">[] = [];
      for (let p = 0; p < 25; p++) {
        const postId = await ctx.db.insert("communityPosts", {
          publicId: `post-${p}`,
          authorId: peerId,
          authorName: "Peer",
          authorAvatarUrl: null,
          sourceStrategyId: deepStratId,
          sourceStrategyPublicId: deepStratPublicId,
          sourceContentVersion: 1,
          snapshotStrategyId: deepStratId,
          snapshotStrategyPublicId: deepStratPublicId,
          shareToken: `tok-${p}`,
          title: `Post ${p}`,
          searchText: `post ${p} peer`,
          mapData: "ascent",
          side: "attack",
          agentTypes: ["jett", "omen"],
          pageCount: 1,
          lineupCount: 0,
          status: "listed",
          starCount: 1,
          copyCount: 1,
          trendScore: 1,
          reportCount: 0,
          publishedAt: now + p,
          updatedAt: now + p,
        });
        postIds.push(postId);
        await ctx.db.insert("communityStars", {
          userId: ownerId,
          postId,
          postPublicId: `post-${p}`,
          createdAt: now + p,
        });
      }
      for (let c = 0; c < 80; c++) {
        await ctx.db.insert("communityCopies", {
          userId: ownerId,
          postId: postIds[c % postIds.length]!,
          postPublicId: `post-${c % postIds.length}`,
          strategyPublicId: `deep-s-${c % 30}`,
          counted: true,
          createdAt: now + c,
        });
      }

      return {
        deepOwnedFolderPublicId,
        sharedRootPublicId,
        deepStratPublicId,
        deepPagePublicId,
      };
    });

    const ownerCtx = t.withIdentity(ownerIdentity);

    const runMeasured = async <T = any>(
      fn: (ctx: any) => Promise<T>,
    ): Promise<{ result: T; stats: ReadStats }> => {
      return await ownerCtx.run(async (ctx) => {
        const m = instrumentDb(ctx);
        const result = await fn(m.ctx);
        return { result, stats: m.stats() };
      });
    };

    const listTreeAll = await runMeasured((ctx) =>
      (foldersApi.listTree as any)._handler(ctx, { scope: "all" }),
    );
    const listTreeOwned = await runMeasured((ctx) =>
      (foldersApi.listTree as any)._handler(ctx, { scope: "owned" }),
    );
    const listDeepFolder = await runMeasured((ctx) =>
      (strategiesApi.listForFolder as any)._handler(ctx, {
        folderPublicId: seeded.deepOwnedFolderPublicId,
        scope: "owned",
        includeAgentTypes: true,
      }),
    );
    const listRootAll = await runMeasured((ctx) =>
      (strategiesApi.listForFolder as any)._handler(ctx, {
        scope: "all",
        includeAgentTypes: true,
      }),
    );
    const listShared = await runMeasured((ctx) =>
      (strategiesApi.listSharedWithMe as any)._handler(ctx, {
        includeAgentTypes: true,
      }),
    );
    const pageFrame = await runMeasured((ctx) =>
      (pageApi.getFrame as any)._handler(ctx, {
        clientProtocolVersion: CURRENT_CLOUD_PROTOCOL_VERSION,
        strategyPublicId: seeded.deepStratPublicId,
        pagePublicId: seeded.deepPagePublicId,
      }),
    );
    const myCopies = await runMeasured((ctx) =>
      (communityApi.listMyCopies as any)._handler(ctx, {}),
    );
    const starred = await runMeasured((ctx) =>
      (communityApi.listStarred as any)._handler(ctx, {}),
    );

    expect(listTreeAll.result.length).toBe(26);
    expect(listTreeAll.stats.waves).toBeLessThanOrEqual(8);
    expect(listTreeAll.stats.getCalls).toBeLessThanOrEqual(2);

    expect(listTreeOwned.result.length).toBe(20);
    expect(listTreeOwned.stats.waves).toBeLessThanOrEqual(5);
    expect(listTreeOwned.stats.getCalls).toBe(0);

    expect(listDeepFolder.result.length).toBe(33);
    expect(listDeepFolder.stats.waves).toBeLessThanOrEqual(5);
    expect(listDeepFolder.stats.getCalls).toBe(0);

    expect(listRootAll.result.length).toBe(30);
    expect(listRootAll.stats.waves).toBeLessThanOrEqual(7);
    expect(listRootAll.stats.getCalls).toBeLessThanOrEqual(16);

    expect(listShared.result.length).toBe(15);
    expect(listShared.stats.waves).toBeLessThanOrEqual(7);
    expect(listShared.stats.getCalls).toBeLessThanOrEqual(16);

    // Owned strategy reads must not walk or read parent folders.
    expect(pageFrame.stats.getCalls).toBe(0);
    expect(pageFrame.stats.waves).toBeLessThanOrEqual(4);

    expect(myCopies.result.length).toBe(80);
    expect(myCopies.stats.waves).toBeLessThanOrEqual(3);
    expect(myCopies.stats.queryCalls).toBeLessThanOrEqual(32);

    expect(starred.result.posts.length).toBe(25);
    expect(starred.stats.waves).toBeLessThanOrEqual(3);
  });
});
