import 'dart:math';
import '../models/brick.dart';

/// Pure, UI-independent result of a 2-bounce BBTAN (Chaos mode) raycast.
/// Used both for accurate aim preview rendering and target brick anticipation.
class ChaosAimResult {
  final double originX;
  final double originY;
  final double rayDirX;
  final double rayDirY;

  final double hitX;
  final double hitY;
  final double hitNormX;
  final double hitNormY;
  final double hitDistance;

  final double bounceDirX;
  final double bounceDirY;

  final double secondHitX;
  final double secondHitY;
  final double secondHitDistance;
  final bool secondHitWasBrick;

  /// The primary brick targeted by this aim (either 1st hit, or 2nd hit via bank shot).
  final Brick? targetBrick;

  /// True when the 1st impact is a wall/ceiling and the reflected beam strikes [targetBrick].
  final bool isBankShot;

  /// True when the full volley damage can destroy [targetBrick] in one turn.
  final bool isLethal;

  const ChaosAimResult({
    required this.originX,
    required this.originY,
    required this.rayDirX,
    required this.rayDirY,
    required this.hitX,
    required this.hitY,
    required this.hitNormX,
    required this.hitNormY,
    required this.hitDistance,
    required this.bounceDirX,
    required this.bounceDirY,
    required this.secondHitX,
    required this.secondHitY,
    required this.secondHitDistance,
    required this.secondHitWasBrick,
    required this.targetBrick,
    required this.isBankShot,
    required this.isLethal,
  });
}

class _RayHit {
  final double distance;
  final double normX;
  final double normY;
  final Brick? brick;

  const _RayHit(this.distance, this.normX, this.normY, this.brick);
}

/// Pure deterministic 2-bounce raycast solver for BBTAN (Chaos) aiming.
/// Computes primary impact, accurate reflected secondary ray clamped to walls/bricks,
/// bank-shot target brick detection, and lethal volley preview.
abstract final class ChaosAimSolver {
  static const double defaultBallRadius = 5.2;
  static const double ceilingYOffset = 36.0;
  static const double defaultMaxBounceLength = 175.0;

  static ChaosAimResult? solve({
    required double originX,
    required double originY,
    required double aimX,
    required double aimY,
    required bool isAiming,
    required double screenWidth,
    required List<Brick> bricks,
    int volleyBallCount = 1,
    int damagePerBall = 1,
    double ballRadius = defaultBallRadius,
    double maxBounceLength = defaultMaxBounceLength,
  }) {
    var dx = aimX - originX;
    var dy = aimY - originY;
    if (!isAiming || dy >= -10.0) {
      dx = 0.0;
      dy = -1.0;
    }

    final angle = atan2(dy, dx);
    final clampedAngle = angle.clamp(-pi + 0.16, -0.16);
    final rayDirX = cos(clampedAngle);
    final rayDirY = sin(clampedAngle);

    final firstHit = _castRay(
      ox: originX,
      oy: originY,
      dirX: rayDirX,
      dirY: rayDirY,
      screenWidth: screenWidth,
      bricks: bricks,
      ballRadius: ballRadius,
      maxDistance: double.infinity,
    );

    if (firstHit == null || firstHit.distance.isInfinite || firstHit.distance <= 0) {
      return null;
    }

    final hitX = originX + rayDirX * firstHit.distance;
    final hitY = originY + rayDirY * firstHit.distance;

    // Reflect direction: v' = v - 2 * (v . n) * n
    final dot = rayDirX * firstHit.normX + rayDirY * firstHit.normY;
    final bounceDirX = rayDirX - 2.0 * dot * firstHit.normX;
    final bounceDirY = rayDirY - 2.0 * dot * firstHit.normY;

    // Cast secondary reflected ray clamped to maxBounceLength so it never passes through walls/bricks.
    final secOriginX = hitX + firstHit.normX * 0.5;
    final secOriginY = hitY + firstHit.normY * 0.5;
    final secondHit = _castRay(
      ox: secOriginX,
      oy: secOriginY,
      dirX: bounceDirX,
      dirY: bounceDirY,
      screenWidth: screenWidth,
      bricks: bricks,
      ballRadius: ballRadius,
      maxDistance: maxBounceLength,
      minDistance: 0.05,
      ignoreBrick: firstHit.brick,
      allowInsideBrickContact: true,
    );

    final double secondDist = secondHit != null
        ? min(secondHit.distance, maxBounceLength)
        : maxBounceLength;
    final secondHitX = secOriginX + bounceDirX * secondDist;
    final secondHitY = secOriginY + bounceDirY * secondDist;
    final secondHitBrick = (secondHit != null && secondHit.distance <= maxBounceLength)
        ? secondHit.brick
        : null;

    final Brick? targetBrick = firstHit.brick ?? secondHitBrick;
    final bool isBankShot = firstHit.brick == null && secondHitBrick != null;
    final int volleyDamage = max(1, volleyBallCount) * max(1, damagePerBall);
    final bool isLethal = targetBrick != null &&
        !targetBrick.isSteel &&
        volleyDamage >= targetBrick.hp;

    return ChaosAimResult(
      originX: originX,
      originY: originY,
      rayDirX: rayDirX,
      rayDirY: rayDirY,
      hitX: hitX,
      hitY: hitY,
      hitNormX: firstHit.normX,
      hitNormY: firstHit.normY,
      hitDistance: firstHit.distance,
      bounceDirX: bounceDirX,
      bounceDirY: bounceDirY,
      secondHitX: secondHitX,
      secondHitY: secondHitY,
      secondHitDistance: secondDist,
      secondHitWasBrick: secondHitBrick != null,
      targetBrick: targetBrick,
      isBankShot: isBankShot,
      isLethal: isLethal,
    );
  }

  static _RayHit? _castRay({
    required double ox,
    required double oy,
    required double dirX,
    required double dirY,
    required double screenWidth,
    required List<Brick> bricks,
    required double ballRadius,
    required double maxDistance,
    double minDistance = 1.0,
    Brick? ignoreBrick,
    bool allowInsideBrickContact = false,
  }) {
    final leftWallX = ballRadius;
    final rightWallX = screenWidth - ballRadius;
    final ceilingY = ceilingYOffset + ballRadius;

    double closestT = maxDistance;
    double hitNormX = 0.0;
    double hitNormY = 1.0;
    Brick? hitBrick;
    bool found = false;

    // Left Wall
    if (dirX < -0.0001) {
      final t = (leftWallX - ox) / dirX;
      if (t > minDistance && t < closestT) {
        closestT = t;
        hitNormX = 1.0;
        hitNormY = 0.0;
        hitBrick = null;
        found = true;
      }
    }
    // Right Wall
    if (dirX > 0.0001) {
      final t = (rightWallX - ox) / dirX;
      if (t > minDistance && t < closestT) {
        closestT = t;
        hitNormX = -1.0;
        hitNormY = 0.0;
        hitBrick = null;
        found = true;
      }
    }
    // Ceiling
    if (dirY < -0.0001) {
      final t = (ceilingY - oy) / dirY;
      if (t > minDistance && t < closestT) {
        closestT = t;
        hitNormX = 0.0;
        hitNormY = 1.0;
        hitBrick = null;
        found = true;
      }
    }

    // Bricks (AABB slab intersection inflated by ballRadius)
    for (int i = 0; i < bricks.length; i++) {
      final b = bricks[i];
      if (!b.isAlive || b.isBallPickup || identical(b, ignoreBrick)) continue;
      final minX = b.x - ballRadius;
      final maxX = b.x + b.width + ballRadius;
      final minY = b.y - ballRadius;
      final maxY = b.y + b.height + ballRadius;

      double tNear = -double.infinity;
      double tFar = double.infinity;
      double nx = 0.0;
      double ny = 0.0;

      if (dirX.abs() > 0.0001) {
        double tx1 = (minX - ox) / dirX;
        double tx2 = (maxX - ox) / dirX;
        double normX1 = -1.0;
        if (tx1 > tx2) {
          final tmp = tx1;
          tx1 = tx2;
          tx2 = tmp;
          normX1 = 1.0;
        }
        if (tx1 > tNear) {
          tNear = tx1;
          nx = normX1;
          ny = 0.0;
        }
        tFar = min(tFar, tx2);
      } else if (ox < minX || ox > maxX) {
        continue;
      }

      if (dirY.abs() > 0.0001) {
        double ty1 = (minY - oy) / dirY;
        double ty2 = (maxY - oy) / dirY;
        double normY1 = -1.0;
        if (ty1 > ty2) {
          final tmp = ty1;
          ty1 = ty2;
          ty2 = tmp;
          normY1 = 1.0;
        }
        if (ty1 > tNear) {
          tNear = ty1;
          nx = 0.0;
          ny = normY1;
        }
        tFar = min(tFar, ty2);
      } else if (oy < minY || oy > maxY) {
        continue;
      }

      if (tFar >= tNear) {
        if (tNear > minDistance && tNear < closestT) {
          closestT = tNear;
          hitNormX = nx;
          hitNormY = ny;
          hitBrick = b;
          found = true;
        } else if (allowInsideBrickContact &&
            tNear <= minDistance &&
            tNear >= -(ballRadius * 1.6) &&
            tFar > minDistance) {
          // Adjacent bricks with chaosGap (8px) < 2*ballRadius (10.4px) have overlapping
          // inflated AABBs; treat immediate entry as a contact at distance 0 so the
          // secondary beam never clips through a neighboring brick.
          final tHit = max(0.0, tNear);
          if (tHit < closestT) {
            closestT = tHit;
            hitNormX = nx;
            hitNormY = ny;
            hitBrick = b;
            found = true;
          }
        }
      }
    }

    if (!found) return null;
    return _RayHit(closestT, hitNormX, hitNormY, hitBrick);
  }
}
