import { describe, expect, test } from "vitest";
import { mapReadsInSlices } from "./lib/entities";

async function mostInFlight(itemCount: number, readsPerItem: number) {
  let inFlight = 0;
  let most = 0;
  const results = await mapReadsInSlices(
    Array.from({ length: itemCount }, (_, index) => index),
    async (item) => {
      inFlight += readsPerItem;
      most = Math.max(most, inFlight);
      await new Promise((resolve) => setTimeout(resolve, 0));
      inFlight -= readsPerItem;
      return item * 2;
    },
    readsPerItem,
  );
  return { most, results };
}

describe("mapReadsInSlices", () => {
  test("keeps half of Convex's 1,000 operations in flight at most", async () => {
    expect((await mostInFlight(1_200, 1)).most).toBe(500);
    expect((await mostInFlight(400, 3)).most).toBe(498);
  });

  test("answers in the order it was asked", async () => {
    const { results } = await mostInFlight(1_001, 3);
    expect(results).toEqual(Array.from({ length: 1_001 }, (_, index) => index * 2));
  });
});
