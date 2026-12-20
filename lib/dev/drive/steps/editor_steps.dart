part of '../drive.dart';

final Map<String, _StepHandler> _editorSteps = {
  'addAgent': (c, step, value, nth) async {
    final id = value as String;
    final agents = c.read(agentProvider.notifier);
    final type = AgentType.values.byName((step['agent'] ?? 'jett') as String);
    final isAlly = step['enemy'] != true;
    final cone = step['cone'] as String?;
    agents.addAgent(
      cone == null
          ? PlacedAgent(
              id: id,
              type: type,
              position: const Offset(500, 500),
              isAlly: isAlly,
            )
          : PlacedViewConeAgent(
              id: id,
              type: type,
              position: const Offset(500, 500),
              presetType: UtilityType.values.byName(cone),
              rotation: _radians(step['facing']),
              length: ((step['length'] ?? 0) as num).toDouble(),
              isAlly: isAlly,
            ),
    );
    if (step.containsKey('at')) {
      await _place(
          id, _point(step, 'at'), (p) => agents.updatePosition(p, id));
    }
  },
  'fillPage': (c, step, value, nth) async {
    int onPage() =>
        c.read(agentProvider).length +
        c.read(abilityProvider).length +
        c.read(drawingProvider).elements.length +
        c.read(textProvider).length +
        c.read(placedImageProvider).images.length +
        c.read(utilityProvider).length;
    final from = onPage();
    final target = (value as num).toInt();
    final agents = c.read(agentProvider.notifier);
    final texts = c.read(textProvider.notifier);
    const types = [
      AgentType.jett,
      AgentType.sova,
      AgentType.sage,
      AgentType.omen,
    ];
    c.read(actionProvider.notifier).performTransaction(
      groups: const [],
      mutation: () {
        for (var n = from; n < target; n++) {
          final at = Offset(60.0 + (n % 40) * 22, 60.0 + (n ~/ 40) * 22);
          if (n.isEven) {
            agents.addAgent(PlacedAgent(
              id: const Uuid().v4(),
              type: types[(n ~/ 2) % types.length],
              position: at,
            ));
          } else {
            texts.addText(PlacedText(
              id: const Uuid().v4(),
              position: at,
              sizeVersion: worldSizedMediaVersion,
            )..text = 'Fill $n');
          }
        }
      },
    );
    await _frames(2);
    final now = onPage();
    _log('FILL the page went from $from to $now items');
    if (from < target && now == from) {
      throw StateError('fillPage added nothing: the page took no edit');
    }
  },
  'addSmoke': (c, step, value, nth) async {
    final id = value as String;
    final abilities = c.read(abilityProvider.notifier);
    abilities.addAbility(
      PlacedAbility(
        data: AgentData.agents[AgentType.brimstone]!.abilities[2],
        position: const Offset(500, 500),
        id: id,
        isAlly: true,
      ),
    );
    await _place(
      id,
      _point(step, 'at'),
      (p) => abilities.updatePosition(p, id),
    );
  },
  'addAbility': (c, step, value, nth) async {
    final id = value as String;
    final abilities = c.read(abilityProvider.notifier);
    final agent = AgentType.values.byName(step['agent'] as String);
    abilities.addAbility(
      PlacedAbility(
        data: AgentData.agents[agent]!.abilities[step['slot'] as int],
        position: const Offset(500, 500),
        id: id,
        isAlly: true,
        rotation: _radians(step['facing']),
      ),
    );
    await _place(
      id,
      _point(step, 'at'),
      (p) => abilities.updatePosition(p, id),
    );
  },
  'addHighTide': (c, step, value, nth) async {
    final id = value as String;
    final abilities = c.read(abilityProvider.notifier);
    abilities.addAbility(
      PlacedAbility(
        data: AgentData.agents[AgentType.harbor]!.abilities[1],
        position: const Offset(500, 500),
        id: id,
        isAlly: true,
        wallPath: step['wall'] == null
            ? null
            : [
                for (final point in step['wall'] as List)
                  Offset(
                    ((point as List)[0] as num).toDouble(),
                    (point[1] as num).toDouble(),
                  ),
              ],
      ),
    );
    await _place(
      id,
      _point(step, 'at'),
      (p) => abilities.updatePosition(p, id),
    );
  },
  'addUtility': (c, step, value, nth) async {
    final id = value as String;
    final utilities = c.read(utilityProvider.notifier);
    final type = UtilityType.values.byName(step['type'] as String);
    final placed = PlacedUtility(
      type: type,
      position: const Offset(500, 500),
      id: id,
      customWidth: type == UtilityType.customRectangle
          ? ((step['size'] ?? 2) as num).toDouble()
          : null,
      customLength: type == UtilityType.customRectangle
          ? ((step['size'] ?? 2) as num).toDouble()
          : null,
      customDiameter: type == UtilityType.customCircle ? 10 : null,
      customColorValue: type == UtilityType.spike ? null : 0xFF22C55E,
      customOpacityPercent: type == UtilityType.spike ? null : 30,
      mapDoor: step['door'] as String?,
      isZone: step['zone'] == true,
    );
    utilities.addUtility(placed);
    if (mapDoorOfRow(placed, c.read(mapProvider).currentMap) == null) {
      await _place(
        id,
        _point(step, 'at'),
        (p) => utilities.updatePosition(p, id),
      );
    }
  },
  'addText': (c, step, value, nth) async {
    final id = value as String;
    final texts = c.read(textProvider.notifier);
    texts.addText(
      PlacedText(
        id: id,
        position: const Offset(500, 500),
        sizeVersion: worldSizedMediaVersion,
      )..text = (step['text'] ?? 'B site') as String,
    );
    await _place(id, _point(step, 'at'), (p) => texts.updatePosition(p, id));
  },
  'addImage': (c, step, value, nth) async {
    final strategy = c.read(strategyProvider);
    final images = c.read(placedImageProvider.notifier);
    await images.addImage(
      imageBytes: await _host.readBytes(value as String),
      strategyId: strategy.strategyId,
      strategySource: strategy.source,
      fileExtension: '.png',
      position: const Offset(500, 500),
    );
    final id = c.read(placedImageProvider).images.last.id;
    await _place(id, _point(step, 'at'), (p) => images.updatePosition(p, id));
  },
  'addLineup': (c, step, value, nth) async {
    final smoke = AgentData.agents[AgentType.brimstone]!.abilities[2];
    final legacy = step['legacy'] == true;
    LineUpGraph one(String n, Offset from, Offset to) => LineUpGraph(
          origins: [
            LineUpOrigin(
              id: 'lo$n',
              agent: PlacedAgent(
                id: 'lo$n',
                type: AgentType.brimstone,
                position: from,
                isAlly: true,
                lineUpID: 'lo$n',
              ),
            ),
          ],
          landings: [
            LineUpLanding(
              id: legacy ? 'lo$n' : 'll$n',
              ability: PlacedAbility(
                id: legacy ? 'lo$n' : 'll$n',
                data: smoke,
                position: to,
                isAlly: true,
                lineUpID: legacy ? 'lo$n' : 'll$n',
              ),
            ),
          ],
          links: [
            LineUpLink(
              id: legacy ? 'lo$n' : 'lk$n',
              originId: 'lo$n',
              landingId: legacy ? 'lo$n' : 'll$n',
              name: 'Smoke $n',
              images: const [],
              youtubeLink: step['youtube'] as String? ?? '',
            ),
          ],
        );
    final lineUps = c.read(lineUpProvider.notifier);
    lineUps.addRecovered(
      one('1$value', const Offset(650, 700), const Offset(760, 560)),
    );
    lineUps.addRecovered(
      one('2$value', const Offset(1050, 760), const Offset(820, 330)),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _frames();
  },
  'removeAgent': (c, step, value, nth) async {
    c.read(agentProvider.notifier).removeAgentAsAction(value as String);
    await _frames();
  },
  'setCaption': (c, step, value, nth) {
    setCaption(c, _shownId(value as String), step['text'] as String);
  },
  'setWeapon': (c, step, value, nth) {
    c.read(agentProvider.notifier).setWeapon(
          _shownId(value as String),
          WeaponType.values.byName(step['weapon'] as String),
        );
  },
  'setWallPath': (c, step, value, nth) {
    c.read(abilityProvider.notifier).setWallPath(_shownId(value as String), [
      for (final point in step['path'] as List)
        Offset(
          ((point as List)[0] as num).toDouble(),
          (point[1] as num).toDouble(),
        ),
    ]);
  },
  'addPage': (c, step, value, nth) async {
    await c.read(strategyProvider.notifier).addPage();
  },
  'openLineup': (c, step, value, nth) async {
    unawaited(
      showDialog<void>(
        context: _elementOf((w) => w is InteractiveMap),
        builder: (_) => CreateLineupDialog(linkId: value as String),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await _frames();
  },
  'interruptPlacement': (c, step, value, nth) async {
    final strategy = c.read(strategyProvider);
    final picture = await _host.readBytes(value as String);
    InterruptedPlacement.interruptNext();
    final bool stillArmed;
    try {
      await c.read(placedImageProvider.notifier).addImage(
            imageBytes: picture,
            strategyId: strategy.strategyId,
            strategySource: strategy.source,
            fileExtension: '.png',
          );
    } finally {
      stillArmed = InterruptedPlacement.disarm();
    }
    if (stillArmed) {
      throw StateError('the placement ended before its upload was staged, '
          'so nothing was interrupted');
    }
    _log(uploadsQueued(
        c,
        'after a placement interrupted once its upload '
        'was staged'));
  },
  'dropOpenPage': (c, step, value, nth) async {
    final strategy = (await const LocalLibrary()
        .readStrategy(c.read(strategyProvider).strategyId!))!;
    final pageId = c.read(strategyPageSessionProvider).activePageId;
    (await const LocalLibrary().changePages(
      strategy.copyWith(
        pages: [
          for (final page in strategy.pages)
            if (page.id != pageId) page,
        ],
      ),
    ))
        .orThrow();
  },
  'exportIca': (c, step, value, nth) async {
    final id = c.read(strategyProvider).strategyId!;
    await c.read(strategyProvider.notifier).forceSaveNow(id);
    await StrategyImportExportService(c)
        .zipStrategy(id: id, outputFilePath: value as String);
  },
  'importIca': (c, step, value, nth) async {
    await StrategyImportExportService(c).loadFromFilePath(value as String);
  },
  'exportCloudIca': (c, step, value, nth) async {
    _log(await exportCloudIca(c));
  },
  'importReplay': (c, step, value, nth) async {
    await c.read(replayLibraryProvider.notifier).import(value as String);
  },
  'openReplay': (c, step, value, nth) async {
    final listing =
        await c.read(replayLibraryProvider.notifier).import(value as String);
    c.read(libraryNavigationProvider).showReplays();
    openReplayListing(appNavigatorKey.currentContext!, listing);
  },
  'seekReplay': (c, step, value, nth) {
    (_elementOf((widget) => widget is ReplayDock).widget as ReplayDock)
        .playback
      ..pause()
      ..seek(value as int);
  },
  'language': (c, step, value, nth) async {
    await c
        .read(appPreferencesProvider.notifier)
        .setLanguageCode(value as String?);
    _log('LANGUAGE ${value ?? 'the system\'s'}');
  },
  'slowMotion': (c, step, value, nth) {
    timeDilation = (value as num).toDouble();
  },
  'intro': (c, step, value, nth) async {
    final run = c.read(launchIntroProvider.notifier);
    final asked = LaunchIntro.named(value as String) ??
        (throw StateError('no launch intro called "$value"'));
    run.state = asked == LaunchIntro.none
        ? null
        : LaunchIntroRun(asked, take: (run.state?.take ?? 0) + 1);
    await _frames();
  },
  'openLink': (c, step, value, nth) async {
    final uri = Uri.parse(switch (step['post']) {
      final String title => buildCommunityPostLink(c
          .read(communityFeedProvider)
          .posts
          .firstWhere((post) => post.title == title)
          .publicId),
      _ => value as String,
    });
    Future<void> deliver() async {
      final postPublicId =
          communityPostIdFromUri(uri, currentOrigin: currentShareOrigin());
      if (postPublicId != null) {
        final opened = Completer<bool>();
        _linksOpening.add(opened.future
            .timeout(const Duration(seconds: 60))
            .then<void>((_) {}, onError: (Object error) {
          _failedSteps++;
          _log('FAIL the link to $postPublicId had not opened or been '
              'refused 60 s after it arrived: $error');
        }));
        c.read(communityPostToOpenProvider.notifier).state =
            PostLinkArrived(postPublicId, opened: opened);
      } else {
        await c
            .read(shareLinkControllerProvider.notifier)
            .handleIncomingUri(uri, source: 'drive');
      }
    }

    switch (step['afterMs']) {
      case final num after:
        _delayedLinks.add(Future<void>.delayed(
          Duration(milliseconds: after.toInt()),
          deliver,
        ).catchError((Object error) {
          _failedSteps++;
          _log('FAIL the link opened ${after.toInt()} ms after its step: '
              '$error');
        }));
      case _:
        await deliver();
    }
  },
  'openShareLink': (c, step, value, nth) async {
    final code = (await _host.readText(value as String)).trim();
    await c.read(shareLinkControllerProvider.notifier).handleIncomingUri(
          Uri.parse(
            buildIcarusShareLink(code, origin: icarusProductionShareOrigin),
          ),
          source: 'drive',
        );
  },
  'signOut': (c, step, value, nth) async {
    final signingOut = c.read(guardedSignOutRequestProvider)(
      appNavigatorKey.currentContext!,
    );
    bool confirm(Widget w) => _hasKey(w, 'sign-out-confirm');
    await _waitFor(() => _countOf(confirm) > 0, 30);
    if (step['says'] case final String says) {
      _centerOf((w) => _isText(w, says));
    }
    if (step['shot'] case final String shot) await _shot(shot);
    await _tap(
        clickableCenterOf(note: _log, confirm, what: 'sign-out confirm'));
    if (!await signingOut) throw StateError('the sign-out was not done');
    await _waitFor(() => c.read(authProvider).user == null, 60);
  },
  'signIn': (c, step, value, nth) async {
    final second = value == 'second';
    final email = _host.email(second: second);
    final signedIn = Supabase.instance.client.auth.currentUser?.email;
    if (signedIn != null && signedIn != email) {
      throw StateError('signed in as $signedIn, not $email');
    }
    if (signedIn == null) {
      final error =
          await c.read(authProvider.notifier).signInWithEmailPassword(
                email: email,
                password: await _host.password(second: second),
              );
      if (error != null) throw StateError(error);
    }
    await _waitFor(() => c.read(authProvider).isConvexUserReady, 60);
  },
  'refreshSession': (c, step, value, nth) async {
    await Supabase.instance.client.auth.refreshSession();
  },
  'reconnect': (c, step, value, nth) async {
    await ConvexClient.instance.reconnect();
  },
  'newLocal': (c, step, value, nth) async {
    await c.read(strategyProvider.notifier).createNewStrategy(
          map: MapValue.values.byName(value as String),
          name: step['name'] as String,
          local: true,
        );
  },
  'newCloud': (c, step, value, nth) async {
    await c.read(strategyProvider.notifier).createNewStrategy(
          map: MapValue.values.byName((step['map'] ?? 'ascent') as String),
          name: value as String,
        );
  },
  'newCloudFolder': (c, step, value, nth) async {
    final id = 'drive-${DateTime.now().microsecondsSinceEpoch}';
    await c
        .read(convexStrategyRepositoryProvider)
        .createFolder(publicId: id, name: value as String);
  },
  'openCloudFolder': (c, step, value, nth) async {
    await _waitFor(
      () => (c.read(cloudFolderTreeProvider).valueOrNull ?? const []).any(
        (entry) => entry.folder.name == value,
      ),
      30,
    );
    final folder = c
        .read(cloudFolderTreeProvider)
        .value!
        .firstWhere((entry) => entry.folder.name == value)
        .folder;
    c
        .read(folderProvider.notifier)
        .openFolder(folderId: folder.id, store: LibraryWorkspace.cloud);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await _frames();
  },
  'shareLink': (c, step, value, nth) async {
    final code = generateIcarusShareCode();
    await c.read(convexStrategyRepositoryProvider).createShareLink(
          targetType: 'strategy',
          targetPublicId: c.read(strategyProvider).strategyId!,
          token: code,
          role: value as String,
        );
    await _host.writeText(step['file'] as String, code);
  },
  'removeMember': (c, step, value, nth) async {
    _log(await removeMember(c));
  },
  'setMemberRole': (c, step, value, nth) async {
    _log(await setMemberRole(c, value as String));
  },
  'forgetStrategyCopy': (c, step, value, nth) async {
    final strategyId = storedCloudStrategy(c);
    final scope = c.read(cloudCopyScopeProvider)!;
    final copy = c.read(cloudStrategyCopyStoreProvider);
    await copy.deleteStrategy(scope, strategyId);
    _log('COPY $strategyId kept on this computer: '
        '${copy.keepsStrategy(scope, strategyId)}');
  },
  'forgetPictureFiles': (c, step, value, nth) async {
    final strategyId = c.read(strategyProvider).strategyId!;
    final folder = await PlacedImageProvider.getImageFolder(strategyId);
    if (await folder.exists()) await folder.delete(recursive: true);
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
    c.read(cloudMediaCacheProvider.notifier).resetStrategy(strategyId);
  },
};
