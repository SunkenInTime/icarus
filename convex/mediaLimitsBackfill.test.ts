import { afterEach, beforeEach, describe, expect, test, vi } from "vitest";
import * as images from "./images";
import {
  candidates,
  countReads,
  createHarness,
  ids,
} from "./mediaLimits.helpers";

beforeEach(() => {
  vi.useFakeTimers();
});

afterEach(() => {
  vi.useRealTimers();
});

describe("the backfill and its gate (large queue)", () => {
  test("an old cleanup job with thousands of images queues them in bounded runs", async () => {
    const { t } = await createHarness({ backfilled: false });
    const { strategyId } = await ids(t);
    const assetPublicIds = Array.from(
      { length: 4250 },
      (_, index) => `old-${index}`,
    );

    const firstRun = await t.run(async (ctx) => {
      const counted = countReads(ctx);
      await (images.markPurgedTombstoneImageAssets as any)._handler(
        counted.ctx,
        { strategyId, assetPublicIds },
      );
      return counted.rangeReads();
    });
    expect(firstRun).toBeLessThanOrEqual(110);
    expect(await candidates(t)).toHaveLength(100);

    await t.finishAllScheduledFunctions(vi.runAllTimers);
    expect(await candidates(t)).toHaveLength(4250);
  });
});
