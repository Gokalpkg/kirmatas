import 'dart:math';
import '../models/brick.dart';
import '../models/level_design.dart';

/// Snapshot of BBTAN (Chaos) board pressure used for danger visuals and
/// fair mercy-cooldown pacing (inspired by Block Blast BoardEvaluator + Mercy Cooldown).
class ChaosBoardHealth {
  /// Normalized threat in [0.0, 1.0], where >= 0.72 indicates severe crowding/pressure.
  final double dangerScore;

  /// True when any solid brick is within 2 descent steps of the Game Over floor line.
  final bool isDangerZone;

  /// True when any solid brick will trigger Game Over on the very next descent.
  final bool isCriticalDanger;

  /// Solid bricks that are 1 descent step away from triggering Game Over.
  final List<Brick> criticalBricks;

  /// Total remaining HP across all alive solid bricks.
  final int totalSolidHp;

  const ChaosBoardHealth({
    required this.dangerScore,
    required this.isDangerZone,
    required this.isCriticalDanger,
    required this.criticalBricks,
    required this.totalSolidHp,
  });

  static const ChaosBoardHealth empty = ChaosBoardHealth(
    dangerScore: 0.0,
    isDangerZone: false,
    isCriticalDanger: false,
    criticalBricks: [],
    totalSolidHp: 0,
  );
}

/// Pure, zero-dependency evaluator for BBTAN (Chaos) board health & mercy fairness.
abstract final class ChaosBoardEvaluator {
  static const double dangerFloorMargin = 36.0;
  static const double mercyDangerThreshold = 0.72;
  static const int mercyCooldownTurns = 3;

  static ChaosBoardHealth evaluate({
    required List<Brick> bricks,
    required double chaosFloorY,
    required int chaosStock,
  }) {
    final dangerLineY = chaosFloorY - dangerFloorMargin;
    const step = LevelDesign.chaosStep;
    const topY = LevelDesign.baseTopMargin;
    final usableSpan = max(step, dangerLineY - topY);

    double lowestBottom = topY;
    int totalHp = 0;
    int solidCount = 0;
    final critical = <Brick>[];
    bool inDangerZone = false;

    for (int i = 0; i < bricks.length; i++) {
      final b = bricks[i];
      if (!b.isAlive || b.isBallPickup || b.isSteel) continue;
      solidCount++;
      totalHp += b.hp;
      final effectiveBottom = max(b.y, b.targetY) + b.height;
      if (effectiveBottom > lowestBottom) {
        lowestBottom = effectiveBottom;
      }
      final remainingDist = dangerLineY - effectiveBottom;
      if (remainingDist <= step * 2.15) {
        inDangerZone = true;
      }
      if (remainingDist <= step * 1.05) {
        critical.add(b);
      }
    }

    if (solidCount == 0) {
      return ChaosBoardHealth.empty;
    }

    // Height threat: 0.0 at top -> 1.0 at dangerLineY
    final heightThreat = ((lowestBottom - topY) / usableSpan).clamp(0.0, 1.0);
    // HP-to-firepower ratio threat: how many full volleys of damage sit on the board
    final firepower = max(3, chaosStock * 3);
    final hpThreat = (totalHp / (firepower * 6.0)).clamp(0.0, 1.0);
    final score = (heightThreat * 0.72 + hpThreat * 0.28).clamp(0.0, 1.0);

    return ChaosBoardHealth(
      dangerScore: score,
      isDangerZone: inDangerZone,
      isCriticalDanger: critical.isNotEmpty,
      criticalBricks: critical,
      totalSolidHp: totalHp,
    );
  }

  /// Returns true when board pressure is high enough to warrant a fair mercy row
  /// (extra +1 ball pickup and slightly softer HP) and the cooldown has expired.
  static bool shouldTriggerMercy(ChaosBoardHealth health, int mercyCooldown) {
    if (mercyCooldown > 0) return false;
    return health.isCriticalDanger || health.dangerScore >= mercyDangerThreshold;
  }
}
