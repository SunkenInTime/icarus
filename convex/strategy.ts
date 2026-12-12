import { query, type QueryCtx } from "./_generated/server";
import { v } from "convex/values";
import type { Doc, Id } from "./_generated/dataModel";
import {
  assertCallerIsAccount,
  assertStrategyReadable,
  getEffectiveStrategyRoleForUser,
  hasRole,
  requireCurrentUser,
  type StrategyRole,
} from "./lib/auth";
import { clientUpgradeRequiredError, invalidPayloadError } from "./lib/errors";
import {
  assertSupportedCloudProtocol,
  cloudProtocolArgs,
} from "./lib/cloudProtocol";
import {
  deleterNamesOf,
  getPageContent,
  hasTrashedPages,
  getStrategyByPublicId,
  listLivePages,
  listTrashedPages,
  mapReadsInSlices,
  sortByNumberField,
} from "./lib/entities";
import { elementFieldLevelArg } from "./lib/elementFields";
import {
  collectReferencedAssetIds,
  getViewerAssetForStrategy,
  serializeAssetForViewer,
  withPictureAliases,
} from "./lib/imageAssets";
import {
  serializeElement,
  serializeLineup,
  serializePageContent,
  serializePageDescriptor,
  serializeStrategyHeader,
  serializeTrashedPageEntry,
} from "./lib/snapshotSerialization";
import { readContentVersion } from "./lib/contentVersions";
import {
  fullStrategySnapshotValidator,
  pageListValidator,
  strategyHeaderValidator,
  strategyShellValidator,
} from "./lib/publicValidators";

export const getShell = query({
  args: {
    ...cloudProtocolArgs,
    strategyPublicId: v.string(),
    // A share link the reader holds (see assertStrategyReadable): lets
    // someone without an account view a strategy shared with them.
    shareToken: v.optional(v.string()),
  },
  returns: strategyShellValidator,
  handler: async (ctx, args) => {
    assertSupportedCloudProtocol(args.clientProtocolVersion);
    const strategy = await getStrategyByPublicId(ctx, args.strategyPublicId);
    const role = await assertStrategyReadable(ctx, strategy, args.shareToken);
    const pages = await listLivePages(ctx, strategy._id);

    return {
      header: serializeStrategyHeader(strategy, role),
      pages: sortByNumberField(pages, "sortIndex").map((page) =>
        serializePageDescriptor(strategy.publicId, page),
      ),
    };
  },
});

export const getPageList = query({
  args: {
    ...cloudProtocolArgs,
    strategyPublicId: v.string(),
    shareToken: v.optional(v.string()),
    accountSubject: v.optional(v.string()),
    includeTrashed: v.optional(v.boolean()),
  },
  returns: pageListValidator,
  handler: async (ctx, args) => {
    assertSupportedCloudProtocol(args.clientProtocolVersion);
    if (args.accountSubject !== undefined) {
      await assertCallerIsAccount(ctx, args.accountSubject);
    }
    const strategy = await getStrategyByPublicId(ctx, args.strategyPublicId);
    const role = await assertStrategyReadable(ctx, strategy, args.shareToken);
    const pages = sortByNumberField(
      await listLivePages(ctx, strategy._id),
      "sortIndex",
    );

    const list = {
      header: serializeStrategyHeader(strategy, role),
      pages: await mapReadsInSlices(pages, async (page) => {
        const content = serializePageContent(
          await getPageContent(ctx, page._id),
        );
        return {
          ...serializePageDescriptor(strategy.publicId, page),
          settings: content.settings,
          contentRevision: content.revision,
          contentCreatedAt: content.createdAt,
          contentUpdatedAt: content.updatedAt,
        };
      }),
    };
    if (args.includeTrashed !== true) return list;
    return {
      ...list,
      trashedPages: await trashedPageEntries(ctx, strategy, role),
    };
  },
});

async function trashedPageEntries(
  ctx: QueryCtx,
  strategy: Doc<"strategies">,
  role: StrategyRole,
) {
  if (!hasRole(role, "editor")) return [];
  const pages = await listTrashedPages(ctx, strategy._id);
  if (pages.length === 0) return [];
  const reader = await requireCurrentUser(ctx);
  const deleterNames = await deleterNamesOf(ctx, pages);
  return pages.map((page) => {
    const name =
      page.deletedBy === undefined ? null : deleterNames.get(page.deletedBy)!;
    return serializeTrashedPageEntry(
      strategy.publicId,
      page,
      page.deletedBy === reader._id
        ? "you"
        : name === null
          ? "unknown"
          : { name },
    );
  });
}

export const getFullSnapshot = query({
  args: {
    ...cloudProtocolArgs,
    strategyPublicId: v.string(),
    shareToken: v.optional(v.string()),
    // Set by clients that ask images:listReferencedAssetIds, not this
    // snapshot, whether an upload is still wanted: a snapshot that leaves
    // the trash's pages out cannot make them drop one. Older clients are
    // refused while the strategy holds trashed pages (see below).
    acceptsTrashedPagesLeftOut: v.optional(v.boolean()),
    // Set by clients that keep an image's picture id (assetId, see
    // collectAssetIdFromElementPayload). Older clients get image payloads
    // without it, as they would write them, and find pictures under each
    // image's own id (withPictureAliases).
    acceptsPictureIds: v.optional(v.boolean()),
    elementFieldLevel: elementFieldLevelArg,
    // Set by clients that keep an offline copy: the answer then carries the
    // strategy's content version, to compare with listContentVersions.
    includeContentVersion: v.optional(v.boolean()),
  },
  returns: fullStrategySnapshotValidator,
  handler: async (ctx, args) => {
    assertSupportedCloudProtocol(args.clientProtocolVersion);
    const strategy = await getStrategyByPublicId(ctx, args.strategyPublicId);
    const role = await assertStrategyReadable(ctx, strategy, args.shareToken);
    // An older client decides from this snapshot whether an upload is still
    // wanted. Without the trash's pages it would drop the bytes of an image
    // on a page that can be restored, so it is told to upgrade instead; its
    // upload check keeps the bytes when the read fails. A reload of the web
    // app is the upgrade.
    if (
      args.acceptsTrashedPagesLeftOut !== true &&
      (await hasTrashedPages(ctx, strategy._id))
    ) {
      throw clientUpgradeRequiredError();
    }
    const orderedPages = sortByNumberField(
      await listLivePages(ctx, strategy._id),
      "sortIndex",
    );
    const [pageReads, contentVersion] = await Promise.all([
      mapReadsInSlices(
        orderedPages,
        (page) =>
          Promise.all([
            ctx.db
              .query("elements")
              .withIndex("by_pageId", (q) => q.eq("pageId", page._id))
              .collect(),
            ctx.db
              .query("lineups")
              .withIndex("by_pageId", (q) => q.eq("pageId", page._id))
              .collect(),
            getPageContent(ctx, page._id),
          ]),
        3,
      ),
      args.includeContentVersion === true
        ? readContentVersion(ctx, strategy._id)
        : undefined,
    ]);
    const elements = pageReads.flatMap(([pageElements]) => pageElements);
    const lineups = pageReads.flatMap(([, pageLineups]) => pageLineups);
    const pageContents = pageReads.map(([, , content]) => content);
    const pagePublicIds = new Map(
      orderedPages.map((page) => [page._id, page.publicId]),
    );
    const visibleElements = elements.filter((element) =>
      pagePublicIds.has(element.pageId),
    );
    const visibleLineups = lineups.filter((lineup) =>
      pagePublicIds.has(lineup.pageId),
    );
    const referencedAssetIds = collectReferencedAssetIds(
      visibleElements,
      visibleLineups,
    );
    const assets = await mapReadsInSlices([...referencedAssetIds], (assetPublicId) =>
      getViewerAssetForStrategy(ctx, strategy._id, assetPublicId),
    );

    return {
      header: serializeStrategyHeader(strategy, role),
      pages: orderedPages.map((page, index) => {
        const content = serializePageContent(pageContents[index]!);
        return {
          ...serializePageDescriptor(strategy.publicId, page),
          settings: content.settings,
          contentRevision: content.revision,
          contentCreatedAt: content.createdAt,
          contentUpdatedAt: content.updatedAt,
        };
      }),
      elements: visibleElements
        .sort((left, right) => left.sortIndex - right.sortIndex)
        .map((element) =>
          serializeElement(
            strategy.publicId,
            pagePublicIds.get(element.pageId)!,
            element,
            args.acceptsPictureIds === true,
            args.elementFieldLevel,
          ),
        ),
      lineups: visibleLineups
        .sort((left, right) => left.sortIndex - right.sortIndex)
        .map((lineup) =>
          serializeLineup(
            strategy.publicId,
            pagePublicIds.get(lineup.pageId)!,
            lineup,
          ),
        ),
      assets: withPictureAliases(
        await mapReadsInSlices(
          assets.filter((asset): asset is Doc<"imageAssets"> => asset !== null),
          (asset) => serializeAssetForViewer(ctx, strategy, asset),
        ),
        visibleElements,
      ).sort((left, right) => left.publicId.localeCompare(right.publicId)),
      ...(contentVersion === undefined ? {} : { contentVersion }),
    };
  },
});

export const MAX_CONTENT_VERSIONS_PER_QUERY = 100;

/// Whether a device's offline copies are still current, without reading
/// the strategies whole. A copy of a full read (getFullSnapshot with
/// includeContentVersion) is current while its header and content version
/// both equal the ones here: the header carries the strategy row and the
/// caller's role, and the content version goes up with every write to the
/// strategy's pages, contents, elements, lineups and images (see
/// lib/contentVersions.ts). "gone" when the strategy is deleted or the caller can
/// no longer read it.
export const listContentVersions = query({
  args: {
    ...cloudProtocolArgs,
    strategyPublicIds: v.array(v.string()),
  },
  returns: v.array(
    v.union(
      v.object({
        strategyPublicId: v.string(),
        status: v.literal("found"),
        header: strategyHeaderValidator,
        contentVersion: v.number(),
      }),
      v.object({
        strategyPublicId: v.string(),
        status: v.literal("gone"),
      }),
    ),
  ),
  handler: async (ctx, args) => {
    assertSupportedCloudProtocol(args.clientProtocolVersion);
    if (args.strategyPublicIds.length > MAX_CONTENT_VERSIONS_PER_QUERY) {
      throw invalidPayloadError(
        `Ask about at most ${MAX_CONTENT_VERSIONS_PER_QUERY} strategies at once.`,
      );
    }
    const user = await requireCurrentUser(ctx);
    return await Promise.all(
      args.strategyPublicIds.map(async (strategyPublicId) => {
        const strategy = await ctx.db
          .query("strategies")
          .withIndex("by_publicId", (q) => q.eq("publicId", strategyPublicId))
          .first();
        const role =
          strategy === null
            ? null
            : await getEffectiveStrategyRoleForUser(ctx, strategy, user._id);
        if (strategy === null || role === null) {
          return { strategyPublicId, status: "gone" as const };
        }
        return {
          strategyPublicId,
          status: "found" as const,
          header: serializeStrategyHeader(strategy, role),
          contentVersion: await readContentVersion(ctx, strategy._id),
        };
      }),
    );
  },
});
