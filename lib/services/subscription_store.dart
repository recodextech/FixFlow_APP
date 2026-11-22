import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/subscription.dart';
import 'api_service.dart';
import 'preferences_service.dart';

/// Cached subscription state for the signed-in contractor.
///
/// Push notifications, the subscription screen and the create-job dialog all
/// read and refresh the same [subscription] notifier.
class SubscriptionStore {
  SubscriptionStore._();

  static final SubscriptionStore instance = SubscriptionStore._();

  final ValueNotifier<Subscription?> subscription = ValueNotifier(null);

  /// True when [subscription] holds sample data because payment-engine could
  /// not be reached (debug builds only).
  bool usingSampleData = false;

  Future<Subscription?>? _inFlight;

  String? get _contractorId => PreferencesService().getContractorId();
  String? get _accountId => PreferencesService().getContractorAccountId();

  /// Fetches the current subscription. Concurrent calls share one request.
  /// Returns null (and keeps the cached value) when it cannot be loaded.
  Future<Subscription?> refresh({String? contractorId}) {
    return _inFlight ??= _load(contractorId).whenComplete(() {
      _inFlight = null;
    });
  }

  Future<Subscription?> _load(String? contractorId) async {
    final id = contractorId ?? _contractorId;
    if (id == null || id.isEmpty) return null;
    try {
      final result = await ApiService().getSubscription(
        contractorId: id,
        accountId: _accountId,
      );
      usingSampleData = false;
      subscription.value = result;
      return result;
    } catch (error) {
      debugPrint('Unable to load subscription: $error');
      if (kDebugMode && (subscription.value == null || usingSampleData)) {
        usingSampleData = true;
        subscription.value = SubscriptionSamples.subscription();
        return subscription.value;
      }
      return null;
    }
  }

  Future<List<Plan>> loadPlans(String kind) async {
    try {
      return await ApiService().getPlans(kind: kind, accountId: _accountId);
    } catch (error) {
      debugPrint('Unable to load $kind plans: $error');
      if (kDebugMode) {
        return kind == PlanKind.addon
            ? SubscriptionSamples.addons
            : SubscriptionSamples.plans;
      }
      rethrow;
    }
  }

  void clear() {
    subscription.value = null;
    usingSampleData = false;
  }
}
