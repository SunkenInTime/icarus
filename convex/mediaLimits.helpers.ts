import {
  convexTest,
  type TestConvexForDataModel,
  type TestConvexForDataModelAndIdentity,
} from "convex-test";
import { makeFunctionReference } from "convex/server";
import { getConvexSize } from "convex/values";
import type { DataModel } from "./_generated/dataModel";
import type { MutationCtx } from "./_generated/server";
import { markAssetReferencesReady } from "./lib/assetReferences";
import { CURRENT_CLOUD_PROTOCOL_VERSION } from "./lib/cloudProtocol";
import schema from "./schema";
import { modules } from "./test.setup";

export const ensureCurrentUser = makeFunctionReference<"mutation">(
  "users:ensureCurrentUser",
);
export const createStrategy = makeFunctionReference<"mutation">(
  "strategies:createWithInitialPage",
);
export const purgeOldTombstones = makeFunctionReference<"mutation">(
  "maintenance:purgeOldTombstones",
);

export type Harness = TestConvexForDataModel<DataModel>;
export type RootHarness = TestConvexForDataModelAndIdentity<DataModel>;

export const protocol = {
  clientProtocolVersion: CURRENT_CLOUD_PROTOCOL_VERSION,
};
export const strategyPublicId = "media-limits";
export const pagePublicId = "media-limits-page";
export const day = 24 * 60 * 60 * 1000;

export async function createHarness(
  { backfilled }: { backfilled: boolean } = { backfilled: true },
): Promise<{ t: RootHarness; owner: Harness }> {
  const t = convexTest(schema, modules);
  if (backfilled) await t.run(markAssetReferencesReady);
  const owner = t.withIdentity({
    issuer: "https://media-limits.test",
    subject: "owner",
    tokenIdentifier: "media-limits|owner",
    name: "Owner",
  });
  await owner.mutation(ensureCurrentUser, protocol);
  await owner.mutation(createStrategy, {
    ...protocol,
    publicId: strategyPublicId,
    name: "Big",
    mapData: "ascent",
    initialPagePublicId: pagePublicId,
    initialPageName: "Page 1",
    initialPageIsAttack: true,
  });
  return { t, owner };
}

export async function ids(t: RootHarness) {
  return await t.run(async (ctx) => {
    const strategy = await ctx.db
      .query("strategies")
      .withIndex("by_publicId", (q) => q.eq("publicId", strategyPublicId))
      .unique();
    const page = await ctx.db
      .query("pages")
      .withIndex("by_publicId", (q) => q.eq("publicId", pagePublicId))
      .unique();
    return { strategyId: strategy!._id, pageId: page!._id };
  });
}

export function countReads<Ctx extends MutationCtx>(ctx: Ctx) {
  let bytes = 0;
  let rangeReads = 0;
  let writes = 0;
  const count = <T>(doc: T): T => {
    if (doc !== null && doc !== undefined) bytes += getConvexSize(doc as any);
    return doc;
  };
  const wrapQuery = (query: any): any =>
    new Proxy(query, {
      get(target, prop) {
        if (prop === Symbol.asyncIterator) {
          return async function* () {
            rangeReads += 1;
            for await (const doc of target) yield count(doc);
          };
        }
        const value = Reflect.get(target, prop, target);
        if (typeof value !== "function") return value;
        return (...args: unknown[]) => {
          const result = value.apply(target, args);
          if (prop === "first" || prop === "unique") {
            rangeReads += 1;
            return result.then(count);
          }
          if (prop === "take" || prop === "collect") {
            rangeReads += 1;
            return result.then((docs: unknown[]) => docs.map(count));
          }
          if (prop === "paginate") {
            rangeReads += 1;
            return result.then((page: { page: unknown[] }) => {
              page.page.forEach(count);
              return page;
            });
          }
          return wrapQuery(result);
        };
      },
    });
  const db = new Proxy(ctx.db, {
    get(target, prop) {
      if (prop === "query") {
        return (table: string) => wrapQuery((target as any).query(table));
      }
      if (prop === "get") {
        return (id: any) => (target as any).get(id).then(count);
      }
      if (prop === "insert" || prop === "patch" || prop === "delete") {
        return (...args: unknown[]) => {
          writes += 1;
          return (target as any)[prop](...args);
        };
      }
      const value = Reflect.get(target, prop, target);
      return typeof value === "function" ? value.bind(target) : value;
    },
  });
  return {
    ctx: { ...ctx, db } as Ctx,
    bytesRead: () => bytes,
    rangeReads: () => rangeReads,
    writes: () => writes,
  };
}

export async function candidates(t: RootHarness) {
  return await t.run(
    async (ctx) => await ctx.db.query("assetReclaimCandidates").collect(),
  );
}
