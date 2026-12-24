import type { Doc, Id } from "./_generated/dataModel";
import type { QueryCtx, MutationCtx } from "./_generated/server";
import { query } from "./_generated/server";
import { mutation } from "./lib/functions";
import { v } from "convex/values";
import {
  assertFolderRole,
  getEffectiveFolderRoleForUser,
  requireCurrentUser,
} from "./lib/auth";
import {
  assertWithinFolder,
  getFolderByPublicId,
  isListed,
  libraryScopeValidator,
  listedStrategiesInFolder,
  mapReadsInSlices,
  matchesScope,
  type LibraryScope,
} from "./lib/entities";
import {
  maxListedAgentTypes,
  readStrategyAgentTypes,
} from "./lib/strategyAgentSummary";
import { isKnownMapName } from "./lib/maps";

import {
  assertSupportedCloudProtocol,
  cloudProtocolArgs,
} from "./lib/cloudProtocol";
import {
  conflictError,
  forbiddenError,
  invalidOpError,
} from "./lib/errors";
import {
  createResultValidator,
  folderSummaryValidator,
  okResultValidator,
} from "./lib/publicValidators";

type AnyCtx = QueryCtx | MutationCtx;

async function listAccessibleFoldersForScope(
  ctx: AnyCtx,
  userId: Id<"users">,
  scope: LibraryScope,
): Promise<
  Array<{ folder: Doc<"folders">; role: "owner" | "editor" | "viewer" }>
> {
  const candidates = new Map<Id<"folders">, Doc<"folders">>();

  if (scope === "owned" || scope === "all") {
    const owned = await ctx.db
      .query("folders")
      .withIndex("by_ownerId", (q) => q.eq("ownerId", userId))
      .collect();
    for (const folder of owned) {
      candidates.set(folder._id, folder);
    }
  }

  if (scope === "shared" || scope === "all") {
    const directShares = await ctx.db
      .query("folderCollaborators")
      .withIndex("by_userId", (q) => q.eq("userId", userId))
      .collect();
    let level = (
      await mapReadsInSlices(directShares, (share) => ctx.db.get(share.folderId))
    ).filter(
      (folder): folder is Doc<"folders"> =>
        folder !== null && folder.ownerId !== userId,
    );

    while (level.length > 0) {
      const added: Doc<"folders">[] = [];
      for (const folder of level) {
        if (candidates.has(folder._id)) {
          continue;
        }
        candidates.set(folder._id, folder);
        added.push(folder);
      }
      const children = await mapReadsInSlices(added, (folder) =>
        ctx.db
          .query("folders")
          .withIndex("by_parentFolderId", (q) => q.eq("parentFolderId", folder._id))
          .collect(),
      );
      level = children.flat().filter((child) => child.ownerId !== userId);
    }
  }

  const folders = [...candidates.values()];
  const roles = await mapReadsInSlices(folders, (folder) =>
    getEffectiveFolderRoleForUser(ctx, folder, userId),
  );
  return folders.flatMap((folder, index) => {
    const role = roles[index]!;
    return role !== null && matchesScope(folder.ownerId, userId, scope)
      ? [{ folder, role }]
      : [];
  });
}

async function assertFolderMoveIsAcyclic(
  ctx: MutationCtx,
  folderId: Id<"folders">,
  proposedParent: Doc<"folders">,
): Promise<void> {
  const visited = new Set<Id<"folders">>();
  let current = proposedParent;

  while (true) {
    if (current._id === folderId) {
      throw invalidOpError("Folder move would create a cycle");
    }
    if (visited.has(current._id)) {
      throw invalidOpError("Parent folder hierarchy contains a cycle");
    }
    visited.add(current._id);

    if (current.parentFolderId === undefined) {
      return;
    }
    const parent = await ctx.db.get(current.parentFolderId);
    if (parent === null) {
      throw invalidOpError("Parent folder hierarchy is invalid");
    }
    current = parent;
  }
}

export const create = mutation({
  args: {
    ...cloudProtocolArgs,
    publicId: v.string(),
    name: v.string(),
    parentFolderPublicId: v.optional(v.string()),
    iconId: v.optional(v.number()),
    iconCodePoint: v.optional(v.number()),
    iconFontFamily: v.optional(v.string()),
    iconFontPackage: v.optional(v.string()),
    color: v.optional(v.string()),
    customColorValue: v.optional(v.number()),
  },
  returns: createResultValidator,
  handler: async (ctx, args) => {
    assertSupportedCloudProtocol(args.clientProtocolVersion);
    const user = await requireCurrentUser(ctx);
    const now = Date.now();

    let parentFolderId: Id<"folders"> | undefined;
    if (args.parentFolderPublicId !== undefined) {
      const parent = await getFolderByPublicId(ctx, args.parentFolderPublicId);
      const { role } = await assertFolderRole(ctx, parent, "owner");
      if (role !== "owner") {
        throw forbiddenError();
      }
      parentFolderId = parent._id;
    }

    const existing = await ctx.db
      .query("folders")
      .withIndex("by_publicId", (q) => q.eq("publicId", args.publicId))
      .collect();
    const existingOwned = existing.find((item) => item.ownerId === user._id);
    if (existingOwned !== undefined) {
      return { ok: true, reused: true } as const;
    }
    if (existing.length > 0) {
      throw conflictError(`Folder publicId already exists: ${args.publicId}`);
    }

    await ctx.db.insert("folders", {
      publicId: args.publicId,
      ownerId: user._id,
      name: args.name,
      parentFolderId,
      iconId: args.iconId,
      iconCodePoint: args.iconCodePoint,
      iconFontFamily: args.iconFontFamily,
      iconFontPackage: args.iconFontPackage,
      color: args.color,
      customColorValue: args.customColorValue,
      createdAt: now,
      updatedAt: now,
    });

    return { ok: true } as const;
  },
});

export const update = mutation({
  args: {
    ...cloudProtocolArgs,
    folderPublicId: v.string(),
    name: v.optional(v.string()),
    iconId: v.optional(v.number()),
    iconCodePoint: v.optional(v.number()),
    iconFontFamily: v.optional(v.string()),
    iconFontPackage: v.optional(v.string()),
    clearIconFontFamily: v.optional(v.boolean()),
    clearIconFontPackage: v.optional(v.boolean()),
    color: v.optional(v.string()),
    customColorValue: v.optional(v.number()),
    clearCustomColorValue: v.optional(v.boolean()),
  },
  returns: okResultValidator,
  handler: async (ctx, args) => {
    assertSupportedCloudProtocol(args.clientProtocolVersion);
    const folder = await getFolderByPublicId(ctx, args.folderPublicId);
    const { role } = await assertFolderRole(ctx, folder, "owner");

    if (role !== "owner") {
      throw forbiddenError();
    }

    const patch: {
      name?: string;
      iconId?: number;
      iconCodePoint?: number;
      iconFontFamily?: string;
      iconFontPackage?: string;
      color?: string;
      customColorValue?: number;
      updatedAt: number;
    } = {
      updatedAt: Date.now(),
    };

    if (args.name !== undefined) {
      patch.name = args.name;
    }
    if (args.iconId !== undefined) {
      patch.iconId = args.iconId;
    }
    if (args.iconCodePoint !== undefined) {
      patch.iconCodePoint = args.iconCodePoint;
    }
    if (args.clearIconFontFamily === true) {
      patch.iconFontFamily = undefined;
    } else if (args.iconFontFamily !== undefined) {
      patch.iconFontFamily = args.iconFontFamily;
    }
    if (args.clearIconFontPackage === true) {
      patch.iconFontPackage = undefined;
    } else if (args.iconFontPackage !== undefined) {
      patch.iconFontPackage = args.iconFontPackage;
    }
    if (args.color !== undefined) {
      patch.color = args.color;
    }
    if (args.clearCustomColorValue === true) {
      patch.customColorValue = undefined;
    } else if (args.customColorValue !== undefined) {
      patch.customColorValue = args.customColorValue;
    }

    await ctx.db.patch(folder._id, patch);
    return { ok: true } as const;
  },
});

export const listTree = query({
  args: {
    scope: libraryScopeValidator,
    includeNewestEditAt: v.optional(v.boolean()),
  },
  returns: v.array(folderSummaryValidator),
  handler: async (ctx, args) => {
    const user = await requireCurrentUser(ctx);
    const scope = args.scope ?? "all";
    const accessible = await listAccessibleFoldersForScope(
      ctx,
      user._id,
      scope,
    );
    const folderLookup = new Map(
      accessible.map(({ folder }) => [folder._id, folder]),
    );
    const summaries = await summariseFolderTrees(
      ctx,
      accessible.map(({ folder }) => folder),
    );

    const summaryFor = ({ newestEditAt, ...summary }: FolderTreeSummary) =>
      args.includeNewestEditAt === true && newestEditAt !== undefined
        ? { ...summary, newestEditAt }
        : summary;

    return accessible
      .sort((a, b) => a.folder.createdAt - b.folder.createdAt)
      .map(({ folder, role }) => ({
        publicId: folder.publicId,
        name: folder.name,
        iconId: folder.iconId ?? null,
        iconCodePoint: folder.iconCodePoint ?? null,
        iconFontFamily: folder.iconFontFamily ?? null,
        iconFontPackage: folder.iconFontPackage ?? null,
        color: folder.color ?? null,
        customColorValue: folder.customColorValue ?? null,
        parentFolderPublicId:
          folder.parentFolderId === undefined
            ? null
            : (folderLookup.get(folder.parentFolderId)?.publicId ?? null),
        createdAt: folder.createdAt,
        updatedAt: folder.updatedAt,
        role,
        ...summaryFor(summaries.get(folder._id)!),
      }));
  },
});

type FolderTreeSummary = {
  strategyCount: number;
  mapPeeks: string[];
  agentTypes: string[];
  newestEditAt?: number;
};

/// One pass over the strategies of every listed folder, then counts roll up
/// from each folder into its ancestors so a parent summarises its whole
/// subtree. Folders outside the list (not accessible) contribute nothing.
async function summariseFolderTrees(
  ctx: AnyCtx,
  folders: Doc<"folders">[],
): Promise<Map<Id<"folders">, FolderTreeSummary>> {
  const listed = new Map(folders.map((folder) => [folder._id, folder]));
  const strategyCounts = new Map<Id<"folders">, number>();
  const mapCounts = new Map<Id<"folders">, Map<string, number>>();
  const agentCounts = new Map<Id<"folders">, Map<string, number>>();
  const newestEdits = new Map<Id<"folders">, number>();
  for (const folder of folders) {
    strategyCounts.set(folder._id, 0);
    mapCounts.set(folder._id, new Map());
    agentCounts.set(folder._id, new Map());
  }
  const bump = (counts: Map<string, number>, key: string) =>
    counts.set(key, (counts.get(key) ?? 0) + 1);

  const strategiesByFolder = await mapReadsInSlices(folders, (folder) =>
    listedStrategiesInFolder(ctx, folder._id),
  );
  const listedStrategies = strategiesByFolder.flat();
  const agentTypesRead = await mapReadsInSlices(listedStrategies, (strategy) =>
    readStrategyAgentTypes(ctx, strategy._id),
  );
  const agentTypes = new Map(
    listedStrategies.map((strategy, index) => [strategy._id, agentTypesRead[index]!]),
  );
  folders.forEach((folder, index) => {
    const strategies = strategiesByFolder[index]!;
    const agentTypesSeen = new Map<string, number>();
    strategies.forEach((strategy) => {
      newestEdits.set(
        folder._id,
        Math.max(newestEdits.get(folder._id) ?? 0, strategy.updatedAt),
      );
      // A row written before maps were checked can hold any string, and
      // every folder above it would return it.
      if (isKnownMapName(strategy.mapData)) {
        bump(mapCounts.get(folder._id)!, strategy.mapData);
      }
      for (const type of agentTypes.get(strategy._id)!) {
        bump(agentTypesSeen, type);
      }
    });
    strategyCounts.set(folder._id, strategies.length);
    agentCounts.set(folder._id, agentTypesSeen);
  });

  const merged = new Map<Id<"folders">, FolderTreeSummary>();
  const totals = new Map<
    Id<"folders">,
    {
      strategies: number;
      maps: Map<string, number>;
      agents: Map<string, number>;
      newestEditAt?: number;
    }
  >();
  for (const folder of folders) {
    totals.set(folder._id, { strategies: 0, maps: new Map(), agents: new Map() });
  }
  const mergeCounts = (into: Map<string, number>, from: Map<string, number>) => {
    for (const [key, count] of from) into.set(key, (into.get(key) ?? 0) + count);
  };
  for (const folder of folders) {
    let current: Doc<"folders"> | undefined = folder;
    const visited = new Set<Id<"folders">>();
    while (current !== undefined && !visited.has(current._id)) {
      visited.add(current._id);
      const total = totals.get(current._id)!;
      total.strategies += strategyCounts.get(folder._id)!;
      mergeCounts(total.maps, mapCounts.get(folder._id)!);
      mergeCounts(total.agents, agentCounts.get(folder._id)!);
      const newestEdit = newestEdits.get(folder._id);
      if (newestEdit !== undefined) {
        total.newestEditAt = Math.max(total.newestEditAt ?? 0, newestEdit);
      }
      const parentId: Id<"folders"> | undefined = current.parentFolderId;
      current = parentId === undefined ? undefined : listed.get(parentId);
    }
  }
  const ranked = (counts: Map<string, number>) =>
    [...counts.entries()]
      .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
      .map(([key]) => key);
  for (const folder of folders) {
    const total = totals.get(folder._id)!;
    merged.set(folder._id, {
      strategyCount: total.strategies,
      mapPeeks: ranked(total.maps).slice(0, 2),
      agentTypes: ranked(total.agents).slice(0, maxListedAgentTypes),
      newestEditAt: total.newestEditAt,
    });
  }
  return merged;
}

export const move = mutation({
  args: {
    ...cloudProtocolArgs,
    folderPublicId: v.string(),
    parentFolderPublicId: v.optional(v.string()),
  },
  returns: okResultValidator,
  handler: async (ctx, args) => {
    assertSupportedCloudProtocol(args.clientProtocolVersion);
    const folder = await getFolderByPublicId(ctx, args.folderPublicId);
    const { role } = await assertFolderRole(ctx, folder, "owner");

    if (role !== "owner") {
      throw forbiddenError();
    }

    let parentFolderId: Id<"folders"> | undefined;
    if (args.parentFolderPublicId !== undefined) {
      const parent = await getFolderByPublicId(ctx, args.parentFolderPublicId);
      const parentAccess = await assertFolderRole(ctx, parent, "owner");
      if (parentAccess.role !== "owner" || parent.ownerId !== folder.ownerId) {
        throw forbiddenError();
      }
      await assertFolderMoveIsAcyclic(ctx, folder._id, parent);
      parentFolderId = parent._id;
    }

    await ctx.db.patch(folder._id, {
      parentFolderId,
      updatedAt: Date.now(),
    });

    return { ok: true } as const;
  },
});

const deleteFolder = mutation({
  args: {
    ...cloudProtocolArgs,
    folderPublicId: v.string(),
    // See assertWithinFolder.
    withinFolderPublicId: v.optional(v.string()),
  },
  returns: okResultValidator,
  handler: async (ctx, args) => {
    assertSupportedCloudProtocol(args.clientProtocolVersion);
    const folder = await getFolderByPublicId(ctx, args.folderPublicId);
    const { role } = await assertFolderRole(ctx, folder, "owner");

    if (role !== "owner") {
      throw forbiddenError();
    }
    await assertWithinFolder(ctx, folder._id, args.withinFolderPublicId);

    const children = await ctx.db
      .query("folders")
      .withIndex("by_parentFolderId", (q) => q.eq("parentFolderId", folder._id))
      .collect();
    if (children.length > 0) {
      throw invalidOpError("Folder has children");
    }

    const strategies = await ctx.db
      .query("strategies")
      .withIndex("by_folderId_and_unfinishedMove_and_deletedAt", (q) =>
        q.eq("folderId", folder._id),
      )
      .collect();
    if (strategies.some(isListed)) {
      throw invalidOpError("Folder has strategies");
    }
    // What is left is listed nowhere, so the folder looks empty: strategies
    // a move left unfinished, which the moving device deletes or finishes,
    // and strategies in the trash, which a restore brings back at the top.
    for (const strategy of strategies) {
      await ctx.db.patch(strategy._id, { folderId: undefined });
    }

    const collaborators = await ctx.db
      .query("folderCollaborators")
      .withIndex("by_folderId", (q) => q.eq("folderId", folder._id))
      .collect();
    for (const collaborator of collaborators) {
      await ctx.db.delete(collaborator._id);
    }

    const links = await ctx.db
      .query("shareLinks")
      .withIndex("by_folderId", (q) => q.eq("folderId", folder._id))
      .collect();
    for (const link of links) {
      await ctx.db.delete(link._id);
    }

    await ctx.db.delete(folder._id);
    return { ok: true } as const;
  },
});

export { deleteFolder as delete };
