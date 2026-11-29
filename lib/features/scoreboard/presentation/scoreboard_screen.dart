import 'package:flutter/material.dart';

import '../../leaderboard/leaderboard_screen.dart';

/// Compatibility wrapper forwarding `/scoreboard` to the Squad-Only [LeaderboardScreen].
class ScoreboardScreen extends StatelessWidget {
  const ScoreboardScreen({super.key});

  @override
  Widget build(BuildContext context) => const LeaderboardScreen();
}
