import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { resolve } from "node:path";
import { convexTest } from "convex-test";
import { makeFunctionReference } from "convex/server";
import { expect, test } from "vitest";
import type { Doc, Id } from "./_generated/dataModel";
import schema from "./schema";
import { modules } from "./test.setup";

const q = (name: string) => makeFunctionReference<"query">(name);
const USERS = ["a", "b", "c", "d"] as const;
const MAPS = ["ascent", "bind", "haven", "not-a-map", "lotus"];
const AGENTS = ["Jett", "Sova", "Omen", "Killjoy", "bad name!"];
const SEEDS = 8;
const RECORDED = resolve(__dirname, "libraryListsRecorded.json");
const ROUNDS = 6;

function rng(seed: number) {
  let s = seed >>> 0;
  return () => {
    s = (s + 0x6d2b79f5) >>> 0;
    let t = s;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function identity(subject: string) {
  return {
    issuer: "https://library-lists.test",
    subject,
    tokenIdentifier: `library-lists|${subject}`,
    name: subject,
  };
}

async function capture(fn: () => Promise<unknown>) {
  try {
    return { ok: await fn() };
  } catch (error) {
    const e = error as { message?: string; data?: unknown };
    return { error: e.data ?? e.message ?? String(error) };
  }
}

test("library lists, folder trees and headers answer each reader as main 336f5bf6d recorded", { timeout: 600_000 }, async () => {
  const answers: Record<string, unknown> = {};
  for (let seed = 1; seed <= SEEDS; seed++) {
    const r = rng(seed);
    const pick = <T>(xs: readonly T[]): T => xs[Math.floor(r() * xs.length)]!;
    const t = convexTest(schema, modules);
    const userIds = new Map<string, Id<"users">>();
    const folders: Id<"folders">[] = [];
    const strategies: Id<"strategies">[] = [];
    let counter = 0;
    const stamp = () => 1_000 + Math.floor(r() * 4) * 10;

    await t.run(async (ctx) => {
      for (const u of USERS) {
        userIds.set(
          u,
          await ctx.db.insert("users", {
            externalId: `library-lists|${u}`,
            displayName: u,
            createdAt: 1,
            updatedAt: 1,
          }),
        );
      }
      const folderCount = 4 + Math.floor(r() * 10);
      for (let i = 0; i < folderCount; i++) {
        const sameOwnerParent = folders.length > 0 && r() < 0.6;
        const parent = sameOwnerParent ? pick(folders) : undefined;
        const parentDoc = parent ? await ctx.db.get(parent) : null;
        const owner =
          parentDoc && r() < 0.85 ? parentDoc.ownerId : userIds.get(pick(USERS))!;
        folders.push(
          await ctx.db.insert("folders", {
            publicId: `f${seed}-${counter++}`,
            ownerId: owner,
            name: `F${i}`,
            ...(parent ? { parentFolderId: parent } : {}),
            ...(r() < 0.3 ? { color: "red", iconId: 3 } : {}),
            createdAt: stamp(),
            updatedAt: stamp(),
          }),
        );
      }
      const strategyCount = 6 + Math.floor(r() * 20);
      for (let i = 0; i < strategyCount; i++) {
        const folderId = r() < 0.65 ? pick(folders) : undefined;
        const folderDoc = folderId ? await ctx.db.get(folderId) : null;
        const owner =
          folderDoc && r() < 0.9 ? folderDoc.ownerId : userIds.get(pick(USERS))!;
        const id = await ctx.db.insert("strategies", {
          publicId: `s${seed}-${counter++}`,
          ownerId: owner,
          ...(folderId ? { folderId } : {}),
          name: `S${i}`,
          mapData: pick(MAPS),
          revision: 1 + Math.floor(r() * 5),
          ...(r() < 0.1 ? { unfinishedMove: true as const } : {}),
          ...(r() < 0.2 ? { themeProfileId: "dusk" } : {}),
          createdAt: stamp(),
          updatedAt: stamp(),
        });
        strategies.push(id);
        const pageCount = Math.floor(r() * 3);
        for (let p = 0; p < pageCount; p++) {
          const pageId = await ctx.db.insert("pages", {
            publicId: `p${seed}-${counter++}`,
            strategyId: id,
            name: `P${p}`,
            sortIndex: p,
            isAttack: r() < 0.5,
            revision: 1,
            createdAt: 1,
            updatedAt: 1,
            ...(r() < 0.15 ? { deletedAt: 5 } : {}),
          });
          await ctx.db.insert("pageContents", {
            pageId,
            revision: 1,
            createdAt: 1,
            updatedAt: 1,
          });
        }
        if (r() < 0.6) {
          await ctx.db.insert("strategyAgentSummaries", {
            strategyId: id,
            agentTypes: AGENTS.filter(() => r() < 0.4),
            updatedAt: 1,
          });
        }
      }
    });

    const share = async (kind: "folder" | "strategy") =>
      t.run(async (ctx) => {
        const userId = userIds.get(pick(USERS))!;
        const role = r() < 0.5 ? ("viewer" as const) : ("editor" as const);
        if (kind === "folder") {
          await ctx.db.insert("folderCollaborators", {
            folderId: pick(folders),
            userId,
            role,
            createdAt: 1,
            updatedAt: 1,
          });
        } else {
          await ctx.db.insert("strategyCollaborators", {
            strategyId: pick(strategies),
            userId,
            role,
            createdAt: 1,
            updatedAt: 1,
          });
        }
      });
    const shareCount = 4 + Math.floor(r() * 14);
    for (let i = 0; i < shareCount; i++) await share(r() < 0.5 ? "folder" : "strategy");

    const mutate = async () => {
      const kind = Math.floor(r() * 9);
      await t.run(async (ctx) => {
        if (kind === 0) {
          const rows = await ctx.db.query("folderCollaborators").collect();
          if (rows.length) await ctx.db.delete(pick(rows)._id);
        } else if (kind === 1) {
          const rows = await ctx.db.query("strategyCollaborators").collect();
          if (rows.length) await ctx.db.delete(pick(rows)._id);
        } else if (kind === 2) {
          const id = pick(strategies);
          if (await ctx.db.get(id)) {
            if (r() < 0.3) await ctx.db.patch(id, { folderId: undefined });
            else await ctx.db.patch(id, { folderId: pick(folders) });
          }
        } else if (kind === 3) {
          const id = pick(folders);
          if (await ctx.db.get(id)) await ctx.db.delete(id);
        } else if (kind === 4) {
          const id = pick(strategies);
          if (await ctx.db.get(id)) await ctx.db.delete(id);
        } else if (kind === 5) {
          const rows = await ctx.db.query("folderCollaborators").collect();
          if (rows.length) {
            const row = pick(rows);
            await ctx.db.insert("folderCollaborators", {
              folderId: row.folderId,
              userId: row.userId,
              role: row.role === "viewer" ? "editor" : "viewer",
              createdAt: 2,
              updatedAt: 2,
            });
          }
        } else if (kind === 6) {
          const id = pick(folders);
          const parent = pick(folders);
          if (id !== parent && (await ctx.db.get(id))) {
            let cursor: Id<"folders"> | undefined = parent;
            let cycle = false;
            for (let i = 0; cursor !== undefined && i < 50; i++) {
              if (cursor === id) cycle = true;
              const doc: Doc<"folders"> | null = await ctx.db.get(cursor);
              cursor = doc?.parentFolderId;
            }
            if (!cycle) await ctx.db.patch(id, { parentFolderId: parent });
          }
        } else if (kind === 7) {
          const rows = await ctx.db.query("strategyCollaborators").collect();
          if (rows.length) {
            const row = pick(rows);
            await ctx.db.patch(row._id, {
              role: row.role === "viewer" ? "editor" : "viewer",
            });
          }
        } else {
          const id = pick(strategies);
          const doc = await ctx.db.get(id);
          if (doc) {
            await ctx.db.patch(id, {
              unfinishedMove: doc.unfinishedMove ? undefined : true,
            });
          }
        }
      });
    };

    for (let round = 0; round < ROUNDS; round++) {
      const folderPublicIds = await t.run(async (ctx) =>
        (await ctx.db.query("folders").collect()).map((f) => f.publicId),
      );
      const strategyPublicIds = await t.run(async (ctx) =>
        (await ctx.db.query("strategies").collect()).map((s) => s.publicId),
      );
      for (const u of USERS) {
        const as = t.withIdentity(identity(u));
        const snap: Record<string, unknown> = {};
        for (const scope of ["owned", "shared", "all", undefined] as const) {
          snap[`listTree:${scope}`] = await capture(() =>
            as.query(q("folders:listTree"), scope ? { scope } : {}),
          );
          for (const agents of [true, false]) {
            snap[`listForFolder:top:${scope}:${agents}`] = await capture(() =>
              as.query(q("strategies:listForFolder"), {
                ...(scope ? { scope } : {}),
                includeAgentTypes: agents,
              }),
            );
            for (const folderPublicId of [...folderPublicIds, "missing-folder"]) {
              snap[`listForFolder:${folderPublicId}:${scope}:${agents}`] =
                await capture(() =>
                  as.query(q("strategies:listForFolder"), {
                    folderPublicId,
                    ...(scope ? { scope } : {}),
                    includeAgentTypes: agents,
                  }),
                );
            }
          }
        }
        for (const agents of [true, false, undefined]) {
          snap[`listSharedWithMe:${agents}`] = await capture(() =>
            as.query(
              q("strategies:listSharedWithMe"),
              agents === undefined ? {} : { includeAgentTypes: agents },
            ),
          );
        }
        for (const strategyPublicId of strategyPublicIds) {
          snap[`getHeader:${strategyPublicId}`] = await capture(() =>
            as.query(q("strategies:getHeader"), { strategyPublicId }),
          );
        }
        answers[`${seed}/${round}/${u}`] = snap;
      }
      const changes = 1 + Math.floor(r() * 4);
      for (let i = 0; i < changes; i++) await mutate();
      if (r() < 0.5) await share(r() < 0.5 ? "folder" : "strategy");
    }
  }
  const digests = Object.fromEntries(
    Object.entries(answers).map(([key, snap]) => [
      key,
      createHash("sha256").update(JSON.stringify(snap)).digest("hex").slice(0, 16),
    ]),
  );
  if (process.env.LIBRARY_LISTS_ANSWERS !== undefined) {
    writeFileSync(process.env.LIBRARY_LISTS_ANSWERS, JSON.stringify(answers, null, 1));
  }
  if (process.env.LIBRARY_LISTS_RECORD !== undefined) {
    writeFileSync(RECORDED, JSON.stringify(digests, null, 2) + "\n");
  }
  expect(digests).toEqual(JSON.parse(readFileSync(RECORDED, "utf8")));
});
