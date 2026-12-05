import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import * as maintenance from "./maintenance";
import {
  countReads,
  createHarness,
  day,
  ids,
  purgeOldTombstones,
} from "./mediaLimits.helpers";
import { insertLineup, oneLineupPayload } from "./testContent.helpers";

beforeEach(() => {
  vi.useFakeTimers();
});

afterEach(() => {
  vi.useRealTimers();
});

describe("purges stay within transaction limits", () => {
  test("lineups showing hundreds of images are purged across runs, each bounded", async () => {
    const { t } = await createHarness();
    const { strategyId, pageId } = await ids(t);
    const longAgo = Date.now() - 40 * day;
    await t.run(async (ctx) => {
      for (let lineup = 0; lineup < 5; lineup++) {
        await insertLineup(ctx, {
          publicId: `many-${lineup}`,
          strategyId,
          pageId,
          payloadKind: "lineups",
          payloadVersion: 1,
          payload: oneLineupPayload(`many-${lineup}`, {
            images: Array.from({ length: 850 }, (_, image) => ({
              id: `image-${lineup}-${image}`,
            })),
          }),
          sortIndex: lineup,
          revision: 2,
          deleted: true,
          createdAt: longAgo,
          updatedAt: longAgo,
        });
      }
    });
    const state = async () =>
      await t.run(async (ctx) => ({
        lineups: (await ctx.db.query("lineups").collect()).length,
        references: (await ctx.db.query("assetReferences").collect()).length,
        candidates: (await ctx.db.query("assetReclaimCandidates").collect())
          .length,
      }));

    const firstRun = await t.run(async (ctx) => {
      const counted = countReads(ctx);
      await (maintenance.purgeOldTombstones as any)._handler(counted.ctx, {});
      return counted.rangeReads();
    });
    expect(firstRun).toBeLessThan(300);
    expect(await state()).toEqual({
      lineups: 5,
      references: 4250 - 200,
      candidates: 200,
    });

    let runs = 1;
    while ((await state()).lineups > 0) {
      await t.mutation(purgeOldTombstones, {});
      runs += 1;
      expect(runs).toBeLessThanOrEqual(22);
    }
    expect(await state()).toEqual({
      lineups: 0,
      references: 0,
      candidates: 4250,
    });
  });
});
