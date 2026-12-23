import 'package:flutter/widgets.dart';
import 'package:icarus/const/agents.dart';
import 'package:icarus/widgets/asset_svg.dart';

abstract final class EditorPictures {
  static const longestWait = Duration(seconds: 1);

  static final List<String> onFirstFrame = [
    for (final role in AgentRole.values)
      'assets/agents/${agentRoleNames[role]!}.webp',
    'assets/eye.webp',
    for (final agent in AgentData.agents.values) agent.iconPath,
  ];

  static Future<void>? _decoded;

  static Future<void> decode(BuildContext context) => _decoded ??= Future.wait([
        for (final asset in onFirstFrame)
          precacheImage(AssetImage(asset), context),
        AssetSvg.decode(context, 'assets/spike.svg'),
      ]).then<void>((_) {});
}
