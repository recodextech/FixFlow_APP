import 'dart:convert';

import 'package:fixflow_app/models/subscription.dart';
import 'package:fixflow_app/providers/language_provider.dart';
import 'package:fixflow_app/screens/subscription_screen.dart';
import 'package:fixflow_app/services/api_service.dart';
import 'package:fixflow_app/services/preferences_service.dart';
import 'package:fixflow_app/services/subscription_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Subscription models', () {
    test('parses the subscription contract and derives usage', () {
      final sub = Subscription.fromJson(
        jsonDecode('''
        {
          "id": "s1",
          "status": "ACTIVE",
          "plan": {"code": "BASIC", "price": 1500, "currency": "LKR", "job_limit": 10},
          "current_period_start": 1762300800000,
          "current_period_end": 1764892800000,
          "job_limit": 10,
          "addon_jobs": 5,
          "remaining_jobs": 4,
          "payment_reference": "AA1111111",
          "prepaid_periods": 1,
          "addons": [
            {"id": "a1", "plan": {"code": "ADDON_5", "price": 1000, "currency": "LKR", "job_limit": 5},
             "period_end": 1765000000000, "remaining_jobs": 2}
          ]
        }
        ''')
            as Map<String, dynamic>,
      );
      expect(sub.plan.code, 'BASIC');
      expect(sub.totalJobs, 15);
      expect(sub.usedJobs, 11);
      expect(sub.addons.single.remainingJobs, 2);
      expect(
        sub.addons.single.periodEnd!.millisecondsSinceEpoch,
        1765000000000,
      );
      expect(sub.paymentReference, 'AA1111111');
      expect(sub.prepaidPeriods, 1);
      expect(sub.currentPeriodEnd!.millisecondsSinceEpoch, 1764892800000);
    });

    test('parses card auto renewal', () {
      final sub = Subscription.fromJson({
        'id': 's1',
        'status': 'ACTIVE',
        'plan': {
          'code': 'GROWTH',
          'price': 1990,
          'currency': 'LKR',
          'job_limit': 20,
        },
        'remaining_jobs': 20,
        'card_payments': true,
        'auto_renew': {
          'provider': 'PAYHERE',
          'plan_code': 'GROWTH',
          'amount': 1990,
          'currency': 'LKR',
          'next_date': '2026-12-28',
          'payment_id': 'p1',
        },
      });
      expect(sub.cardPayments, isTrue);
      expect(sub.autoRenew!.planCode, 'GROWTH');
      expect(sub.autoRenew!.nextDate, DateTime(2026, 12, 28));
      final roundTrip = Subscription.fromJson(sub.toJson());
      expect(roundTrip.autoRenew!.nextDate, DateTime(2026, 12, 28));
      expect(roundTrip.cardPayments, isTrue);

      final none = Subscription.fromJson({'auto_renew': null});
      expect(none.autoRenew, isNull);
      expect(none.cardPayments, isFalse);
    });

    test('shows a renewal date only while it is ahead', () {
      AutoRenew renewing(DateTime? next) => AutoRenew(
        provider: 'PAYHERE',
        planCode: 'STARTER',
        amount: 990,
        currency: 'LKR',
        nextDate: next,
      );
      final now = DateTime(2026, 11, 29, 9, 30);
      expect(
        renewing(DateTime(2026, 12, 29)).upcomingDate(now: now),
        DateTime(2026, 12, 29),
      );
      // the sandbox charges its test renewal at once and sends today's date
      expect(renewing(DateTime(2026, 11, 29)).upcomingDate(now: now), isNull);
      expect(renewing(DateTime(2026, 11, 28)).upcomingDate(now: now), isNull);
      expect(renewing(null).upcomingDate(now: now), isNull);
      // parsed from the backend's YYYY-MM-DD
      final parsed = AutoRenew.fromJson({'next_date': '2026-11-29'});
      expect(parsed.upcomingDate(now: now), isNull);
    });

    test('builds the PayHere payment object from the checkout', () {
      final payment = SubscriptionScreen.payHerePaymentObject({
        'sandbox': true,
        'merchant_id': '1211149',
        'order_id': 'o1',
        'amount': 1990,
        'currency': 'LKR',
        'recurrence': '1 Month',
        'duration': 'Forever',
        'hash': 'ABC',
      });
      expect(payment['amount'], isA<double>());
      expect(payment['amount'], 1990.0);
      expect(payment.containsKey('hash'), isFalse);
      expect(payment['recurrence'], '1 Month');
      expect(payment['sandbox'], isTrue);
    });

    test('parses plans', () {
      final plan = Plan.fromJson({
        'id': 'p1',
        'code': 'ADDON_5',
        'kind': 'ADDON',
        'name': '5 jobs',
        'price': 750,
        'currency': 'USD',
        'job_limit': 5,
      });
      expect(plan.isAddon, isTrue);
      expect(plan.isFree, isFalse);
      expect(plan.currency, 'USD');
    });
  });

  test('ApiException recognises the quota-exceeded error', () {
    const e = ApiException(
      message: 'quota',
      statusCode: 402,
      errorCode: ApiException.quotaExceededCode,
      data: {'remaining': 0},
    );
    expect(e.isQuotaExceeded, isTrue);
    expect(e.remaining, 0);
    expect(
      const ApiException(message: 'x', statusCode: 400).isQuotaExceeded,
      isFalse,
    );
  });

  group('SubscriptionScreen', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await PreferencesService().init();
      SubscriptionStore.instance.clear();
    });

    /// With no [cached] subscription the backend call fails (no network in
    /// tests) and the store falls back to sample data. A [cached] one is kept.
    Future<void> pumpScreen(WidgetTester tester, {Subscription? cached}) async {
      await tester.binding.setSurfaceSize(const Size(400, 2600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      SubscriptionStore.instance.subscription.value = cached;
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => LanguageProvider(),
          child: const MaterialApp(
            home: SubscriptionScreen(contractorId: 'c1'),
          ),
        ),
      );
      // Let the real (failing) backend calls finish outside the fake clock.
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
      await tester.pump();
      await tester.pump();
    }

    testWidgets('renders usage, plans and add-ons from sample data', (
      tester,
    ) async {
      await pumpScreen(tester);

      expect(SubscriptionStore.instance.usingSampleData, isTrue);
      expect(
        find.text('Server unavailable. Showing sample data.'),
        findsOneWidget,
      );

      expect(find.text('1 / 2 jobs used'), findsOneWidget);
      expect(find.textContaining('Resets on'), findsOneWidget);
      expect(find.text('Current plan'), findsOneWidget);
      // FREE is current: the four paid plans offer Subscribe, FREE offers nothing.
      expect(
        find.widgetWithText(ElevatedButton, 'Subscribe'),
        findsNWidgets(4),
      );
      expect(find.text('Buy 5 more jobs'), findsOneWidget);
      expect(find.text('Buy 15 more jobs'), findsOneWidget);
      // bank transfers are gone, so the transfer reference isn't shown
      expect(find.text('AA1111111'), findsNothing);
      // FREE has nothing to pay for.
      expect(find.text('Pay next month'), findsNothing);
    });

    testWidgets('paid plan offers next month, ends and prepaid notes', (
      tester,
    ) async {
      final now = DateTime.now().toUtc();
      Subscription growth({int prepaid = 0}) => Subscription(
        id: 's1',
        status: SubscriptionStatus.active,
        plan: const PlanSnapshot(
          code: 'GROWTH',
          price: 1990,
          currency: 'LKR',
          jobLimit: 20,
        ),
        currentPeriodStart: now,
        currentPeriodEnd: now.add(const Duration(days: 30)),
        jobLimit: 20,
        addonJobs: 5,
        remainingJobs: 3,
        paymentReference: 'AA1111111',
        prepaidPeriods: prepaid,
        addons: [
          AddonPack(
            id: 'a1',
            plan: const PlanSnapshot(
              code: 'ADDON_5',
              price: 1000,
              currency: 'LKR',
              jobLimit: 5,
            ),
            periodEnd: now.add(const Duration(days: 20)),
            remainingJobs: 2,
          ),
        ],
      );
      await pumpScreen(tester, cached: growth());

      expect(find.text('22 / 25 jobs used'), findsOneWidget);
      expect(
        find.textContaining('2 of 5 add-on jobs left until'),
        findsOneWidget,
      );
      // PRO and BUSINESS cost more than GROWTH; STARTER is a switch down
      expect(find.widgetWithText(ElevatedButton, 'Upgrade'), findsNWidgets(2));
      expect(
        find.widgetWithText(ElevatedButton, 'Pay next month'),
        findsOneWidget,
      );
      // not paid for next month yet: the plan ends with this month
      expect(find.textContaining('Ends on'), findsOneWidget);

      SubscriptionStore.instance.subscription.value = growth(prepaid: 2);
      await tester.pump();
      expect(find.text('Paid for the next 2 months'), findsOneWidget);
      expect(find.textContaining('Ends on'), findsNothing);
    });

    Subscription cardSubscription({AutoRenew? autoRenew}) {
      final now = DateTime.now().toUtc();
      return Subscription(
        id: 's1',
        status: SubscriptionStatus.active,
        plan: const PlanSnapshot(
          code: 'GROWTH',
          price: 1990,
          currency: 'LKR',
          jobLimit: 20,
        ),
        currentPeriodStart: now,
        currentPeriodEnd: now.add(const Duration(days: 30)),
        jobLimit: 20,
        remainingJobs: 20,
        paymentReference: 'AA1111111',
        cardPayments: true,
        autoRenew: autoRenew,
      );
    }

    testWidgets('card payments offer card only', (tester) async {
      await pumpScreen(tester, cached: cardSubscription());

      await tester.tap(find.widgetWithText(ElevatedButton, 'Upgrade').first);
      await tester.pumpAndSettle();
      expect(find.text('How would you like to pay?'), findsOneWidget);
      expect(find.text('Pay by card'), findsOneWidget);
      expect(
        find.text('Renews automatically each month. Cancel anytime.'),
        findsOneWidget,
      );
      expect(find.text('Pay by bank transfer'), findsNothing);
    });

    testWidgets('a plan renewing by card shows the renewal and can cancel it', (
      tester,
    ) async {
      final today = DateTime.now();
      final next = DateTime(today.year, today.month, today.day + 30);
      await pumpScreen(
        tester,
        cached: cardSubscription(
          autoRenew: AutoRenew(
            provider: 'PAYHERE',
            planCode: 'GROWTH',
            amount: 1990,
            currency: 'LKR',
            nextDate: next,
          ),
        ),
      );

      expect(
        find.text(
          'Renews automatically by card on ${DateFormat('d MMM yyyy').format(next)}',
        ),
        findsOneWidget,
      );
      expect(find.text('Cancel auto-renew'), findsOneWidget);
      // renewing by card: the plan doesn't end with this month
      expect(find.textContaining('Ends on'), findsNothing);

      await tester.tap(find.text('Cancel auto-renew'));
      await tester.pumpAndSettle();
      expect(find.text('Stop automatic renewal?'), findsOneWidget);
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(find.text('Stop automatic renewal?'), findsNothing);
    });

    testWidgets(
      'a renewal date of today, as the sandbox sends, shows no date',
      (tester) async {
        final today = DateTime.now();
        await pumpScreen(
          tester,
          cached: cardSubscription(
            autoRenew: AutoRenew(
              provider: 'PAYHERE',
              planCode: 'GROWTH',
              amount: 1990,
              currency: 'LKR',
              nextDate: DateTime(today.year, today.month, today.day),
            ),
          ),
        );

        expect(
          find.text('Renews automatically by card each month'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Renews automatically by card on'),
          findsNothing,
        );
      },
    );
  });
}
