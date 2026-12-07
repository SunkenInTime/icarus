import type { TestConvexForDataModelAndIdentity } from "convex-test";
import { makeFunctionReference } from "convex/server";
import type { DataModel } from "./_generated/dataModel";
import { getStrategyRowByPublicId, TRASH_RETENTION_MS } from "./lib/entities";

export const purgeTrashedStrategies = makeFunctionReference<"mutation">(
  "maintenance:purgeTrashedStrategies",
);

export async function purgeFromTrash(
  t: TestConvexForDataModelAndIdentity<DataModel>,
  strategyPublicId: string,
): Promise<void> {
  await t.run(async (ctx) => {
    const strategy = await getStrategyRowByPublicId(ctx, strategyPublicId);
    if (strategy?.deletedAt === undefined) {
      throw new Error(`${strategyPublicId} is not in the trash`);
    }
    await ctx.db.patch(strategy._id, {
      deletedAt: strategy.deletedAt - TRASH_RETENTION_MS,
    });
  });
  await t.mutation(purgeTrashedStrategies, {});
  const left = await t.run((ctx) =>
    getStrategyRowByPublicId(ctx, strategyPublicId),
  );
  if (left !== null) throw new Error(`${strategyPublicId} was not purged`);
}
