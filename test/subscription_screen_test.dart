import 'dart:convert';

import 'package:fixflow_app/models/subscription.dart';
import 'package:fixflow_app/providers/language_provider.dart';
import 'package:fixflow_app/screens/subscription_screen.dart';
import 'package:fixflow_app/services/api_service.dart';
import 'package:fixflow_app/services/preferences_service.dart';
import 'package:fixflow_app/services/subscription_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
      expect(sub.addons.single.periodEnd!.millisecondsSinceEpoch, 1765000000000);
      expect(sub.paymentReference, 'AA1111111');
      expect(sub.prepaidPeriods, 1);
      expect(sub.currentPeriodEnd!.millisecondsSinceEpoch, 1764892800000);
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

    test('parses bank transfer details', () {
      final bank = BankTransferDetails.fromJson({
        'bank_name': 'Bank',
        'account_name': 'FixFlow',
        'account_number': '0012345678',
        'branch': 'Colombo',
        'reference': 'AA1111111',
        'currency': 'LKR',
      });
      expect(bank.isConfigured, isTrue);
      expect(bank.reference, 'AA1111111');
      expect(BankTransferDetails.fromJson(const {}).isConfigured, isFalse);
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
      await tester.binding.setSurfaceSize(const Size(400, 1400));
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
      // FREE is current: paid plans offer Subscribe, FREE offers nothing.
      expect(
        find.widgetWithText(ElevatedButton, 'Subscribe'),
        findsNWidgets(2),
      );
      expect(find.text('Buy 5 more jobs'), findsOneWidget);
      expect(find.text('Payment reference: '), findsOneWidget);
      expect(find.text('AA1111111'), findsOneWidget);
      // FREE has nothing to pay for.
      expect(find.text('Pay next month'), findsNothing);
    });

    testWidgets('paid plan offers next month, ends and prepaid notes', (
      tester,
    ) async {
      final now = DateTime.now().toUtc();
      Subscription basic({int prepaid = 0}) => Subscription(
        id: 's1',
        status: SubscriptionStatus.active,
        plan: const PlanSnapshot(
          code: 'BASIC',
          price: 1500,
          currency: 'LKR',
          jobLimit: 10,
        ),
        currentPeriodStart: now,
        currentPeriodEnd: now.add(const Duration(days: 30)),
        jobLimit: 10,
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
      await pumpScreen(tester, cached: basic());

      expect(find.text('12 / 15 jobs used'), findsOneWidget);
      expect(find.textContaining('2 of 5 add-on jobs left until'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Upgrade'), findsOneWidget);
      expect(
        find.widgetWithText(ElevatedButton, 'Pay next month'),
        findsOneWidget,
      );
      // not paid for next month yet: the plan ends with this month
      expect(find.textContaining('Ends on'), findsOneWidget);

      SubscriptionStore.instance.subscription.value = basic(prepaid: 2);
      await tester.pump();
      expect(find.text('Paid for the next 2 months'), findsOneWidget);
      expect(find.textContaining('Ends on'), findsNothing);
    });
  });
}
