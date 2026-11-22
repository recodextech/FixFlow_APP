import 'package:fixflow_app/models/subscription.dart';
import 'package:fixflow_app/providers/language_provider.dart';
import 'package:fixflow_app/screens/subscription_screen.dart';
import 'package:fixflow_app/services/preferences_service.dart';
import 'package:fixflow_app/services/subscription_store.dart';
import 'package:fixflow_app/widgets/subscription_prompt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Subscription _sub({
  required String code,
  required double price,
  required int jobLimit,
  required int remaining,
  int addonJobs = 0,
}) => Subscription(
  id: 's1',
  status: 'ACTIVE',
  plan: PlanSnapshot(
    code: code,
    price: price,
    currency: 'LKR',
    jobLimit: jobLimit,
  ),
  jobLimit: jobLimit,
  addonJobs: addonJobs,
  remainingJobs: remaining,
);

void main() {
  group('subscriptionPromptFor', () {
    test('nothing until the subscription is loaded', () {
      expect(subscriptionPromptFor(null), isNull);
    });

    test('limit reached on any plan when no job is left', () {
      expect(
        subscriptionPromptFor(
          _sub(code: 'FREE', price: 0, jobLimit: 1, remaining: 0),
        ),
        SubscriptionPromptKind.limitReached,
      );
      expect(
        subscriptionPromptFor(
          _sub(code: 'BASIC', price: 1000, jobLimit: 10, remaining: 0),
        ),
        SubscriptionPromptKind.limitReached,
      );
    });

    test('FREE with jobs left asks to subscribe', () {
      expect(
        subscriptionPromptFor(
          _sub(code: 'FREE', price: 0, jobLimit: 1, remaining: 1),
        ),
        SubscriptionPromptKind.freePlan,
      );
    });

    test('a paid or granted plan with jobs left shows nothing', () {
      expect(
        subscriptionPromptFor(
          _sub(code: 'BASIC', price: 1000, jobLimit: 10, remaining: 4),
        ),
        isNull,
      );
      // an admin grant is BASIC at price 0, not the FREE plan
      expect(
        subscriptionPromptFor(
          _sub(code: 'BASIC', price: 0, jobLimit: 10, remaining: 4),
        ),
        isNull,
      );
    });

    test('add-on jobs left keep FREE from looking exhausted', () {
      expect(
        subscriptionPromptFor(
          _sub(code: 'FREE', price: 0, jobLimit: 1, addonJobs: 5, remaining: 3),
        ),
        SubscriptionPromptKind.freePlan,
      );
    });
  });

  group('SubscriptionPrompt', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await PreferencesService().init();
      SubscriptionStore.instance.clear();
    });

    Future<void> pump(WidgetTester tester, Subscription? sub) async {
      SubscriptionStore.instance.subscription.value = sub;
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => LanguageProvider(),
          child: const MaterialApp(
            home: Scaffold(body: SubscriptionPrompt(contractorId: 'c1')),
          ),
        ),
      );
    }

    testWidgets('limit reached shows the used jobs and Get more jobs', (
      tester,
    ) async {
      await pump(
        tester,
        _sub(
          code: 'BASIC',
          price: 1000,
          jobLimit: 10,
          addonJobs: 5,
          remaining: 0,
        ),
      );

      expect(find.text('Job limit reached'), findsOneWidget);
      expect(
        find.text(
          'You\'ve used all 15 jobs. Get a plan or extra jobs to post more.',
        ),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(ElevatedButton, 'Get more jobs'),
        findsOneWidget,
      );
    });

    testWidgets('FREE plan invites to subscribe', (tester) async {
      await pump(
        tester,
        _sub(code: 'FREE', price: 0, jobLimit: 1, remaining: 1),
      );

      expect(find.text('Free plan'), findsOneWidget);
      expect(
        find.text('1 jobs left. Subscribe to get more jobs.'),
        findsOneWidget,
      );
      expect(find.widgetWithText(ElevatedButton, 'Subscribe'), findsOneWidget);
    });

    testWidgets('hidden on a paid plan with jobs left', (tester) async {
      await pump(
        tester,
        _sub(code: 'PRO', price: 2500, jobLimit: 30, remaining: 12),
      );

      expect(find.byKey(const Key('subscription-prompt')), findsNothing);
    });

    testWidgets('appears when the last job is used', (tester) async {
      await pump(
        tester,
        _sub(code: 'BASIC', price: 1000, jobLimit: 10, remaining: 1),
      );
      expect(find.byKey(const Key('subscription-prompt')), findsNothing);

      SubscriptionStore.instance.subscription.value = _sub(
        code: 'BASIC',
        price: 1000,
        jobLimit: 10,
        remaining: 0,
      );
      await tester.pump();

      expect(find.text('Job limit reached'), findsOneWidget);
    });

    testWidgets('the button opens the subscription screen', (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pump(
        tester,
        _sub(code: 'FREE', price: 0, jobLimit: 1, remaining: 0),
      );

      await tester.tap(find.widgetWithText(ElevatedButton, 'Get more jobs'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(SubscriptionScreen), findsOneWidget);
    });
  });
}
