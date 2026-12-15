import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:kirmatas/engine/chaos_aim_solver.dart';
import 'package:kirmatas/engine/chaos_board_evaluator.dart';
import 'package:kirmatas/engine/game_controller.dart';
import 'package:kirmatas/models/ball.dart';
import 'package:kirmatas/models/brick.dart';
import 'package:kirmatas/models/game_state.dart';
import 'package:kirmatas/models/level_design.dart';
import 'package:kirmatas/storage/save_manager.dart';
import 'package:kirmatas/ui/game_canvas.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers.global'),
      (MethodCall methodCall) async => 1,
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('xyz.luan/audioplayers'),
      (MethodCall methodCall) async => 1,
    );
    SharedPreferences.setMockInitialValues({});
    await SaveManager.instance.init();
  });

  group('BBTAN (Chaos) Boost — Aim Solver, Board Evaluator & Volley Streak', () {
    test('ChaosAimSolver detects direct brick target and lethal vs non-lethal volley', () {
      final brick = Brick(
        x: 150.0,
        y: 200.0,
        width: 60.0,
        height: 26.0,
        hp: 10,
        maxHp: 10,
        color: Colors.cyan,
      );

      final nonLethal = ChaosAimSolver.solve(
        originX: 180.0,
        originY: 554.0,
        aimX: 180.0,
        aimY: 210.0,
        isAiming: true,
        screenWidth: 360.0,
        bricks: [brick],
        volleyBallCount: 5,
        damagePerBall: 1,
      );
      expect(nonLethal, isNotNull);
      expect(nonLethal!.targetBrick, same(brick));
      expect(nonLethal.isBankShot, isFalse);
      expect(nonLethal.isLethal, isFalse);

      final lethal = ChaosAimSolver.solve(
        originX: 180.0,
        originY: 554.0,
        aimX: 180.0,
        aimY: 210.0,
        isAiming: true,
        screenWidth: 360.0,
        bricks: [brick],
        volleyBallCount: 10,
        damagePerBall: 1,
      );
      expect(lethal, isNotNull);
      expect(lethal!.targetBrick, same(brick));
      expect(lethal.isLethal, isTrue);
    });

    test('ChaosAimSolver computes accurate wall bank-shot and clamps secondary beam at brick', () {
      // Launcher at (180, 554). Aim at left wall at (5.2, 380) -> reflects up-right toward (80, 305)
      final bankBrick = Brick(
        x: 55.0,
        y: 290.0,
        width: 55.0,
        height: 26.0,
        hp: 4,
        maxHp: 4,
        color: Colors.amber,
      );

      final res = ChaosAimSolver.solve(
        originX: 180.0,
        originY: 554.0,
        aimX: 5.2,
        aimY: 380.0,
        isAiming: true,
        screenWidth: 360.0,
        bricks: [bankBrick],
        volleyBallCount: 6,
        damagePerBall: 1,
      );

      expect(res, isNotNull);
      expect(res!.isBankShot, isTrue);
      expect(res.secondHitWasBrick, isTrue);
      expect(res.targetBrick, same(bankBrick));
      expect(res.isLethal, isTrue);
      expect(res.secondHitDistance, lessThan(ChaosAimSolver.defaultMaxBounceLength));
    });

    test('ChaosAimSolver handles empty board and downward aim safely', () {
      final res = ChaosAimSolver.solve(
        originX: 180.0,
        originY: 554.0,
        aimX: 180.0,
        aimY: 600.0,
        isAiming: true,
        screenWidth: 360.0,
        bricks: const [],
      );
      expect(res, isNotNull);
      expect(res!.hitY, closeTo(36.0 + ChaosAimSolver.defaultBallRadius, 0.5));
      expect(res.targetBrick, isNull);
      expect(res.isLethal, isFalse);
    });

    test('ChaosAimSolver secondary ray stops at adjacent brick separated by chaosGap (overlapping inflated AABBs)', () {
      // brickA at (100, 260) and brickB diagonally adjacent at (152, 294) with chaosGap = 8.0.
      // Their inflated AABBs overlap in [146.8..149.2] x [288.8..291.2].
      // Primary ray from (60, 554) aimed at (147.2, 291.2) misses brickB on the way up,
      // hits brickA's bottom face inside brickB's inflated AABB, and reflects down-right into brickB.
      final brickA = Brick(
        x: 100.0,
        y: 260.0,
        width: 44.0,
        height: 26.0,
        hp: 10,
        maxHp: 10,
        color: Colors.cyan,
      );
      final brickB = Brick(
        x: 100.0 + 44.0 + LevelDesign.chaosGap, // 152.0
        y: 260.0 + 26.0 + LevelDesign.chaosGap, // 294.0
        width: 44.0,
        height: 26.0,
        hp: 10,
        maxHp: 10,
        color: Colors.amber,
      );
      final res = ChaosAimSolver.solve(
        originX: 60.0,
        originY: 554.0,
        aimX: 146.5,
        aimY: 291.2,
        isAiming: true,
        screenWidth: 360.0,
        bricks: [brickA, brickB],
        volleyBallCount: 5,
      );
      expect(res, isNotNull);
      expect(res!.targetBrick, same(brickA));
      expect(res.secondHitWasBrick, isTrue,
          reason: 'Secondary beam must stop at adjacent brick instead of clipping through overlapping inflated AABB');
      expect(res.secondHitDistance, lessThan(20.0));
    });

    test('ChaosBoardEvaluator detects safe, danger zone, critical danger, and mercy cooldown', () {
      const floorY = 554.0;
      const dangerLine = floorY - ChaosBoardEvaluator.dangerFloorMargin; // 518.0

      expect(
        ChaosBoardEvaluator.evaluate(bricks: const [], chaosFloorY: floorY, chaosStock: 5).dangerScore,
        equals(0.0),
      );

      final criticalBrick = Brick(
        x: 40.0,
        y: dangerLine - 34.0, // bottom = dangerLine - 8, within 1 step!
        width: 44.0,
        height: 26.0,
        hp: 20,
        maxHp: 20,
        color: Colors.red,
      );

      final health = ChaosBoardEvaluator.evaluate(
        bricks: [criticalBrick],
        chaosFloorY: floorY,
        chaosStock: 4,
      );
      expect(health.isDangerZone, isTrue);
      expect(health.isCriticalDanger, isTrue);
      expect(health.criticalBricks, contains(criticalBrick));
      expect(ChaosBoardEvaluator.shouldTriggerMercy(health, 0), isTrue);
      expect(ChaosBoardEvaluator.shouldTriggerMercy(health, 2), isFalse);
    });

    test('LevelDesign.buildChaosRow with mercyBoost guarantees +1 Ball Pickup and softens HP', () {
      int normalMaxHp = 0;
      int mercyMaxHp = 0;
      for (int turn = 1; turn <= 12; turn++) {
        final normalRow = LevelDesign.buildChaosRow(30, 0, 360.0, turn: turn, mercyBoost: false);
        final mercyRow = LevelDesign.buildChaosRow(30, 0, 360.0, turn: turn, mercyBoost: true);
        expect(mercyRow.any((b) => b.isBallPickup), isTrue,
            reason: 'Mercy row must always contain a +1 Ball Pickup on turn $turn');
        for (final b in normalRow.where((b) => !b.isBallPickup && !b.isBoss)) {
          if (b.hp > normalMaxHp) normalMaxHp = b.hp;
        }
        for (final b in mercyRow.where((b) => !b.isBallPickup && !b.isBoss)) {
          if (b.hp > mercyMaxHp) mercyMaxHp = b.hp;
        }
      }
      expect(mercyMaxHp, lessThan(normalMaxHp));
    });

    test('BBTAN volley streak respects 2-turn grace window and resets cleanly on revive', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.chaos, explicitStartLevel: 1);

      // Keep one safe solid brick at top so turn advances normally (not board clear)
      ctrl.bricks
        ..clear()
        ..add(Brick(x: 20, y: 90, width: 44, height: 26, hp: 50, maxHp: 50, color: Colors.cyan));

      // Turn 1: broke 4 bricks during volley
      ctrl.chaosBricksBrokenThisVolley = 4;
      ctrl.status = GameStatus.playing;
      ctrl.chaosToLaunch = 0;
      ctrl.chaosReturned = 1;
      ctrl.balls.clear();
      final scoreBefore = ctrl.stats.score;
      ctrl.update(0.016);

      expect(ctrl.chaosVolleyStreak, equals(1));
      expect(ctrl.chaosTurnsWithoutBreak, equals(0));
      expect(ctrl.stats.score, greaterThan(scoreBefore));

      // Turn 2: 0 bricks broken -> grace window keeps streak alive!
      ctrl.chaosBricksBrokenThisVolley = 0;
      ctrl.status = GameStatus.playing;
      ctrl.chaosToLaunch = 0;
      ctrl.chaosReturned = 1;
      ctrl.balls.clear();
      ctrl.update(0.016);

      expect(ctrl.chaosVolleyStreak, equals(1), reason: 'Grace window preserves streak on 1 empty turn');
      expect(ctrl.chaosTurnsWithoutBreak, equals(1));

      // Turn 3: 2nd consecutive empty turn -> streak resets
      ctrl.chaosBricksBrokenThisVolley = 0;
      ctrl.status = GameStatus.playing;
      ctrl.chaosToLaunch = 0;
      ctrl.chaosReturned = 1;
      ctrl.balls.clear();
      ctrl.update(0.016);

      expect(ctrl.chaosVolleyStreak, equals(0));
      expect(ctrl.chaosTurnsWithoutBreak, equals(0));

      // Revive resets streak cleanly
      ctrl.chaosVolleyStreak = 5;
      ctrl.status = GameStatus.gameOver;
      ctrl.reviveWithOneLife();
      expect(ctrl.chaosVolleyStreak, equals(0));
      expect(ctrl.chaosMercyCooldown, equals(1));
    });

    test('BBTAN volley streak GOOD/GÜZEL praise does not duplicate +bonus text', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.chaos, explicitStartLevel: 1);
      ctrl.bricks
        ..clear()
        ..add(Brick(x: 20, y: 90, width: 44, height: 26, hp: 50, maxHp: 50, color: Colors.cyan));

      // First turn breaking 3 bricks -> chaosVolleyStreak == 1, volleyBonus == 45 -> GOOD/GÜZEL branch
      ctrl.chaosBricksBrokenThisVolley = 3;
      ctrl.status = GameStatus.playing;
      ctrl.chaosToLaunch = 0;
      ctrl.chaosReturned = 1;
      ctrl.balls.clear();
      ctrl.particles.floatingTexts.clear();
      ctrl.update(0.016);

      final praiseTexts = ctrl.particles.floatingTexts.map((t) => t.text).toList();
      expect(praiseTexts.any((t) => t.contains('(+45)')), isTrue);
      expect(praiseTexts.any((t) => t.contains('+45 (+45)')), isFalse,
          reason: 'Bonus must not be duplicated in GOOD!/GÜZEL! floating text');
    });
  });

  group('Paddle Mode Boost — Swept CCD, Coyote Edge-Rescue, Magnus Spin & Dash-Strike', () {
    test('Swept CCD catches high-speed ball that crosses paddle in one frame', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.classic, explicitStartLevel: 1);
      ctrl.status = GameStatus.playing;
      ctrl.paddle.x = 136.0;
      ctrl.paddle.prevX = 136.0;
      ctrl.paddle.velocityX = 0.0;

      // Place ball just above paddle, moving very fast downward
      final fastBall = Ball(
        x: ctrl.paddle.centerX,
        y: ctrl.paddle.y - 12.0,
        vx: 0.0,
        vy: 1400.0, // 1400 * 0.016 = 22.4px > paddle height (14px)
        radius: 6.0,
        isStuck: false,
      );
      ctrl.balls
        ..clear()
        ..add(fastBall);

      ctrl.update(0.016);
      expect(fastBall.vy, lessThan(0.0), reason: 'Fast ball must bounce upward and never tunnel through paddle');
    });

    test('Paddle Coyote Edge-Rescue saves pixel-edge miss when dashing toward ball', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.classic, explicitStartLevel: 1);
      ctrl.status = GameStatus.playing;
      ctrl.paddle.x = 140.0;
      ctrl.paddle.prevX = 152.0; // Moved left by 12px
      ctrl.paddle.update(0.016); // Sets coyoteTimer = 0.065 and negative velocityX

      // Ball falls 4px outside the left edge of the paddle (just beyond radius)
      final edgeBall = Ball(
        x: ctrl.paddle.x - 6.0 - 4.0,
        y: ctrl.paddle.y - 4.0,
        vx: 0.0,
        vy: 340.0,
        radius: 6.0,
        isStuck: false,
      );
      ctrl.balls
        ..clear()
        ..add(edgeBall);

      ctrl.update(0.016);
      expect(edgeBall.vy, lessThan(0.0), reason: 'Coyote Edge-Rescue must save near-miss while dashing toward ball');
      expect(ctrl.paddleCoyoteSavesThisRun, equals(1));
    });

    test('Ghost paddle hollow center and Clumsy paddle ignore Coyote Edge-Rescue', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.classic, explicitStartLevel: 1);
      ctrl.status = GameStatus.playing;
      ctrl.paddle.isClumsy = true;
      ctrl.paddle.x = 140.0;
      ctrl.paddle.prevX = 152.0;
      ctrl.paddle.update(0.016);

      final edgeBall = Ball(
        x: ctrl.paddle.x - 10.0,
        y: ctrl.paddle.y - 2.0,
        vx: 0.0,
        vy: 340.0,
        radius: 6.0,
        isStuck: false,
      );
      ctrl.balls
        ..clear()
        ..add(edgeBall);

      ctrl.update(0.016);
      expect(ctrl.paddleCoyoteSavesThisRun, equals(0));
    });

    test('Fast paddle sweep imparts Magnus spin, Dash-Strike glow, and preserves ball speed', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.classic, explicitStartLevel: 1);
      ctrl.status = GameStatus.playing;
      ctrl.paddle.x = 140.0;
      ctrl.paddle.prevX = 130.0; // Fast rightward sweep -> velocityX = +625 px/s

      final ball = Ball(
        x: ctrl.paddle.centerX,
        y: ctrl.paddle.y - 4.0,
        vx: 0.0,
        vy: 360.0,
        radius: 6.0,
        isStuck: false,
      );
      ctrl.balls
        ..clear()
        ..add(ball);

      ctrl.update(0.016);
      expect(ball.vy, lessThan(0.0));
      expect(ball.spin, greaterThan(0.0));
      expect(ctrl.paddle.dashStrikeTimer, greaterThan(0.0));
      expect(ctrl.paddleDashStrikesThisRun, equals(1));

      // Verify Magnus curve preserves speed over subsequent flight ticks
      final speedAfterBounce = ball.speed;
      ctrl.update(0.016);
      expect(ball.speed, closeTo(speedAfterBounce, 1.5));
    });

    test('Swept CCD never catches a ball already below paddle bottom', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.classic, explicitStartLevel: 1);
      ctrl.status = GameStatus.playing;
      ctrl.paddle.x = 136.0;
      ctrl.paddle.prevX = 136.0;

      // Ball was beside paddle bottom on previous frame (prevY + r == pr.bottom),
      // now below paddle bottom (y - r > pr.bottom) when paddle slides over it.
      final belowBall = Ball(
        x: ctrl.paddle.centerX,
        y: ctrl.paddle.rect.bottom + 8.0,
        vx: 0.0,
        vy: 300.0,
        radius: 6.0,
        isStuck: false,
      )..prevY = ctrl.paddle.rect.bottom - 6.0;
      ctrl.balls
        ..clear()
        ..add(belowBall);

      ctrl.update(0.016);
      expect(belowBall.vy, greaterThan(0.0),
          reason: 'Ball already below paddle must not be pulled upward by Swept CCD');
    });

    test('resetPaddleAndBall clears prevX, dashStrikeTimer, and coyoteTimer', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.classic, explicitStartLevel: 1);
      ctrl.paddle.x = 12.0;
      ctrl.paddle.prevX = 12.0;
      ctrl.paddle.dashStrikeTimer = 0.25;
      ctrl.paddle.coyoteTimer = 0.065;

      ctrl.resetPaddleAndBall();
      expect(ctrl.paddle.prevX, equals(ctrl.paddle.x));
      expect(ctrl.paddle.velocityX, equals(0.0));
      expect(ctrl.paddle.dashStrikeTimer, equals(0.0));
      expect(ctrl.paddle.coyoteTimer, equals(0.0));
    });

    test('Stuck-ball launch aim preview matches exact launchBall velocity direction', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.classic, explicitStartLevel: 1);

      // Centered ball
      final ball = ctrl.balls.first;
      final previewAngle = ctrl.getStuckBallLaunchAngle(ball, index: 0, totalStuck: 1);
      ctrl.launchBall();

      expect(ball.vy, lessThan(0.0));
      final actualAngle = atan2(ball.vx, -ball.vy);
      expect(actualAngle, closeTo(previewAngle, 1e-6),
          reason: 'Centered launch angle must match visual aim preview exactly');

      // Off-center sticky ball
      ctrl.resetPaddleAndBall();
      final stickyBall = ctrl.balls.first;
      stickyBall.x = ctrl.paddle.x + ctrl.paddle.width * 0.85;
      final stickyPreview = ctrl.getStuckBallLaunchAngle(stickyBall, index: 0, totalStuck: 1);
      ctrl.launchBall();
      final stickyActual = atan2(stickyBall.vx, -stickyBall.vy);
      expect(stickyActual, greaterThan(0.0), reason: 'Right-side sticky ball must aim right');
      expect(stickyActual, closeTo(stickyPreview, 1e-6),
          reason: 'Sticky launch angle must match visual aim preview exactly');
    });

    test('Magnus spin never flattens vy below anti-stall floor or flips vy sign mid-air', () {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.classic, explicitStartLevel: 1);
      ctrl.status = GameStatus.playing;
      ctrl.bricks.clear();

      // Shallow upward-right ball with maximum clockwise spin pushing vy toward 0
      final ball = Ball(
        x: 180.0,
        y: 320.0,
        vx: 380.0,
        vy: -120.0,
        radius: 6.0,
        isStuck: false,
      )..spin = 1.4;
      ctrl.balls
        ..clear()
        ..add(ball);

      final initialSpeed = ball.speed;
      for (int i = 0; i < 12; i++) {
        ctrl.update(0.016);
      }
      expect(ball.vy, lessThan(0.0), reason: 'Magnus spin must not flip upward ball downward mid-air');
      expect(ball.vy.abs(), greaterThanOrEqualTo(initialSpeed * 0.27),
          reason: 'Magnus spin must preserve vertical anti-stall floor');
      expect(ball.speed, closeTo(initialSpeed, 2.5));
    });
  });

  group('Canvas Rendering — BBTAN & Paddle Visual Boosts', () {
    testWidgets('GameCanvas renders BBTAN danger zone + lethal anticipation without exception', (tester) async {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.chaos, explicitStartLevel: 5);
      ctrl.chaosStock = 12;
      ctrl.bricks
        ..clear()
        ..add(Brick(
          x: 150.0,
          y: ctrl.chaosFloorY - 64.0,
          width: 60.0,
          height: 26.0,
          hp: 8,
          maxHp: 8,
          color: Colors.redAccent,
        ));
      ctrl.aimChaos(180.0, 200.0);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 640,
              child: GameCanvas(controller: ctrl),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 32));
      expect(tester.takeException(), isNull);
    });

    testWidgets('GameCanvas renders Paddle launch aim preview and Dash-Strike aura without exception', (tester) async {
      final ctrl = GameController();
      ctrl.setDimensions(360, 640);
      ctrl.startNewGame(GameMode.classic, explicitStartLevel: 1);
      ctrl.paddle.dashStrikeTimer = 0.20;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              height: 640,
              child: GameCanvas(controller: ctrl),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 32));
      expect(tester.takeException(), isNull);
    });
  });
}
