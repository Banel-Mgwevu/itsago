import 'app_log.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'analytics_service.dart';
import 'cloud_function_service.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart'
    show InAppPurchaseAndroidPlatformAddition, GooglePlayProductDetails;
import 'package:in_app_purchase_android/billing_client_wrappers.dart'
    show PurchaseStateWrapper;
import 'package:in_app_purchase_storekit/in_app_purchase_storekit.dart';
import 'package:in_app_purchase_storekit/store_kit_wrappers.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';

class SubscriptionService {
  static final SubscriptionService _instance = SubscriptionService._internal();
  factory SubscriptionService() => _instance;
  SubscriptionService._internal();

  final InAppPurchase _inAppPurchase = InAppPurchase.instance;
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final FirebaseAuth _auth = FirebaseAuth.instance;
  
  late StreamSubscription<List<PurchaseDetails>> _subscription;
  bool _isAvailable = false;
  List<ProductDetails> _products = [];
  bool _listening = false;

  /// Broadcast stream the paywall modal listens to while it is open.
  final StreamController<SubscriptionEvent> _events =
      StreamController<SubscriptionEvent>.broadcast();
  Stream<SubscriptionEvent> get events => _events.stream;

  /// iPhone/iPad: Apple's own sheet for App Store offer codes (made in App
  /// Store Connect). A redeemed code arrives as a normal purchase through
  /// the purchase stream and is verified like any other. Returns false if
  /// the sheet couldn't be shown.
  Future<bool> presentOfferCodeSheet() async {
    if (!Platform.isIOS) return false;
    try {
      await _inAppPurchase
          .getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>()
          .presentCodeRedemptionSheet();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The R80/month base plan as loaded from Google Play (null until loaded).
  ProductDetails? get monthlyProduct => _findPlan(monthlyBasePlanId);

  /// The R828/year base plan (null until loaded, or if it isn't live yet).
  ProductDetails? get annualProduct => _findPlan(annualBasePlanId);

  ProductDetails? _findPlan(String basePlanId) {
    if (Platform.isIOS) {
      final wanted = basePlanId == annualBasePlanId
          ? iosAnnualProductId
          : iosMonthlyProductId;
      for (final p in _products) {
        if (p.id == wanted) return p;
      }
      return null;
    }
    for (final p in _products) {
      if (p.id != monthlyProductId) continue;
      final plan = _basePlanOf(p);
      // iOS / non-Play products have no base plan - treat as monthly.
      if (plan == basePlanId || (plan == null && basePlanId == monthlyBasePlanId)) {
        return p;
      }
    }
    return null;
  }

  static String? _basePlanOf(ProductDetails p) {
    if (p is GooglePlayProductDetails && p.subscriptionIndex != null) {
      return p.productDetails
          .subscriptionOfferDetails![p.subscriptionIndex!].basePlanId;
    }
    return null;
  }
  
  // Play Console: subscription "itsago_paid", base plan "itsagopaid"
  // (monthly, auto-renewing, R80/month). The price shown in the app comes
  // straight from Google Play, so changing it in Play Console is enough.
  static const String monthlyProductId = 'itsago_paid';
  static const String monthlyBasePlanId = 'itsagopaid';

  /// Annual base plan on the SAME subscription (R828/year = R69 x 12).
  /// Create it in Play Console: itsago_paid > Add base plan > "itsagoannual".
  static const String annualBasePlanId = 'itsagoannual';

  /// Kept only for backwards compatibility with the old product id. It is
  /// no longer sold, but anyone still holding an active one keeps premium.
  static const String annualProductId = 'itsago_annual_prod';
  static const Set<String> _kLegacyProductIds = <String>{
    'itsago_prod',
    'itsago_annual_prod',
  };

  /// Products the paywall loads and sells on Android.
  static const Set<String> _kProductIds = <String>{
    monthlyProductId,
  };

  /// App Store has no "base plans": monthly and annual are two separate
  /// auto-renewable products in one subscription group ("ITSAGO Premium").
  /// Create them in App Store Connect with exactly these IDs.
  static const String iosMonthlyProductId = 'itsago_premium_monthly';
  static const String iosAnnualProductId  = 'itsago_premium_annual';
  static const Set<String> _kIosProductIds = <String>{
    iosMonthlyProductId,
    iosAnnualProductId,
  };

  static Set<String> get _productIdsForPlatform =>
      Platform.isIOS ? _kIosProductIds : _kProductIds;

  /// Every product id that grants premium (current + legacy).
  static final Set<String> _kEntitlementProductIds = <String>{
    ..._kProductIds,
    ..._kIosProductIds,
    ..._kLegacyProductIds,
  };

  // Callbacks
  VoidCallback? onPurchaseSuccess;
  Function(String)? onPurchaseError;
  Function(bool)? onPremiumStatusChanged;

  bool get isAvailable => _isAvailable;
  List<ProductDetails> get products => _products;

  Future<void> initialize() async {
    if (kDebugMode) {
      appLog('SubscriptionService: Initializing...');
    }
    
    // Enable pending purchases on Android
    if (Platform.isIOS) {
      final InAppPurchaseStoreKitPlatformAddition iosPlatformAddition =
          _inAppPurchase.getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>();
      await iosPlatformAddition.setDelegate(ExamplePaymentQueueDelegate());
    }

    _isAvailable = await _inAppPurchase.isAvailable();
    
    if (!_isAvailable) {
      _reportStoreProblem('Store not available (isAvailable() returned false)');
      return;
    }

    // Listen to purchase updates (only once, even if initialize runs again)
    if (!_listening) {
      _subscription = _inAppPurchase.purchaseStream.listen(
        _onPurchaseUpdate,
        onDone: _updateStreamOnDone,
        onError: _updateStreamOnError,
      );
      _listening = true;
    }

    await _loadProducts();
    await _checkExistingPurchases();

    // Monthly subscriptions can lapse - make sure premium is switched off
    // for anyone whose subscription is no longer active on Google Play.
    await _refreshEntitlement();
    
    // Sync with Firestore if user is authenticated
    await _syncWithFirestore();
    
    if (kDebugMode) {
      appLog('SubscriptionService: Initialization complete');
    }
  }

  Future<void> _loadProducts() async {
    try {
      final ProductDetailsResponse response = await _inAppPurchase.queryProductDetails(_productIdsForPlatform);
      
      if (response.error != null) {
        _reportStoreProblem('Product query error: ${response.error!.code} '
            '${response.error!.message}');
      }
      if (response.notFoundIDs.isNotEmpty) {
        _reportStoreProblem('Products not found: ${response.notFoundIDs.join(', ')} '
            '(asked for ${_productIdsForPlatform.join(', ')})');
      }
      
      _products = _pickBasePlanOffers(response.productDetails);
      
      if (kDebugMode) {
        appLog('SubscriptionService: Loaded ${_products.length} products');
        for (var product in _products) {
          appLog('Product: ${product.id} - ${product.title} - ${product.price}');
        }
      }
    } catch (e) {
      _reportStoreProblem('Error loading products: $e');
      rethrow;
    }
  }

  /// Store problems are logged in release builds too (appLog is debug-only),
  /// so an empty paywall on a TestFlight or App Review device shows up in
  /// Crashlytics as a non-fatal with the exact cause. Product ids and store
  /// error codes only - no personal data.
  void _reportStoreProblem(String message) {
    final line = 'SubscriptionService [${Platform.operatingSystem}]: $message';
    debugPrint(line);
    try {
      FirebaseCrashlytics.instance.log(line);
      FirebaseCrashlytics.instance.recordError(
          Exception(message), null,
          reason: 'store products unavailable', fatal: false);
    } catch (_) {}
  }

  /// On Android, Google Play returns one ProductDetails per base plan/offer
  /// of a subscription. Keep exactly one entry per product: the
  /// "itsagopaid" base plan (the plain R80/month price, no promo offer).
  List<ProductDetails> _pickBasePlanOffers(List<ProductDetails> all) {
    if (!Platform.isAndroid) return all;

    const wantedPlans = {monthlyBasePlanId, annualBasePlanId};
    final Map<String, ProductDetails> picked = {};
    for (final product in all) {
      if (product is GooglePlayProductDetails &&
          product.subscriptionIndex != null) {
        final offer = product.productDetails
            .subscriptionOfferDetails![product.subscriptionIndex!];
        final isWantedBasePlan = product.id == monthlyProductId
            ? wantedPlans.contains(offer.basePlanId)
            : true;
        // offerId == null means the base plan itself, not a promo offer.
        // Keyed per base plan so monthly and annual both survive.
        if (isWantedBasePlan && offer.offerId == null) {
          picked['${product.id}:${offer.basePlanId}'] = product;
        }
      } else {
        picked.putIfAbsent(product.id, () => product);
      }
    }
    return picked.values.toList();
  }

  /// Makes sure the store is connected and the subscription is loaded.
  /// Safe to call many times - the paywall calls it before every purchase,
  /// so a failed start-up (no network, Play Store updating) heals itself.
  Future<void> ensureReady() async {
    if (!_isAvailable) {
      await initialize();
      return;
    }
    if (monthlyProduct == null) {
      await _loadProducts();
    }
  }

  Future<List<ProductDetails>> getAvailableProducts() async {
    if (_products.isEmpty) {
      await _loadProducts();
    }
    return _products;
  }

  Future<bool> purchaseSubscription(String productId) async {
    if (!_isAvailable) {
      throw Exception('Store not available');
    }

    final ProductDetails productDetails = _products.firstWhere(
      (product) => product.id == productId,
      orElse: () => throw Exception('Product not found: $productId'),
    );

    if (kDebugMode) {
      appLog('SubscriptionService: Starting purchase for ${productDetails.id}');
    }

    final PurchaseParam purchaseParam = PurchaseParam(
      productDetails: productDetails,
    );

    try {
      final bool success = await _inAppPurchase.buyNonConsumable(
        purchaseParam: purchaseParam,
      );
      
      if (kDebugMode) {
        appLog('SubscriptionService: Purchase initiated: $success');
      }
      
      return success;
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Purchase error: $e');
      }
      rethrow;
    }
  }

  /// Buys a specific base plan (monthly or annual) - use this from the
  /// paywall, since both plans share the product id "itsago_paid".
  Future<bool> purchaseProduct(ProductDetails productDetails) async {
    if (!_isAvailable) throw Exception('Store not available');
    if (kDebugMode) {
      appLog('SubscriptionService: Starting purchase for '
          '${productDetails.id} (${_basePlanOf(productDetails) ?? 'default'})');
    }
    await _finishStaleIosTransactions();
    return _inAppPurchase.buyNonConsumable(
      purchaseParam: PurchaseParam(productDetails: productDetails),
    );
  }

  /// iOS: StoreKit refuses a new purchase ("storekit_duplicate_product_object")
  /// while an old transaction for the same product is still unfinished in the
  /// payment queue - e.g. a failed or cancelled attempt that was never closed.
  /// Finish those leftovers first. Successful purchases ("purchased") are left
  /// alone so the normal purchase flow can verify and finish them.
  Future<void> _finishStaleIosTransactions() async {
    if (!Platform.isIOS) return;
    try {
      final queue = SKPaymentQueueWrapper();
      final transactions = await queue.transactions();
      for (final t in transactions) {
        final s = t.transactionState;
        if (s == SKPaymentTransactionStateWrapper.failed ||
            s == SKPaymentTransactionStateWrapper.restored) {
          await queue.finishTransaction(t);
          if (kDebugMode) {
            appLog('SubscriptionService: finished stale iOS transaction '
                '${t.payment.productIdentifier} ($s)');
          }
        }
      }
    } catch (e) {
      if (kDebugMode) appLog('SubscriptionService: could not clear iOS queue: $e');
    }
  }

  Future<void> restorePurchases() async {
    if (!_isAvailable) {
      throw Exception('Store not available');
    }

    try {
      if (kDebugMode) {
        appLog('SubscriptionService: Restoring purchases...');
      }
      
      await _inAppPurchase.restorePurchases();
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Restore error: $e');
      }
      rethrow;
    }
  }

  Future<void> _checkExistingPurchases() async {
    // iOS: never restore automatically. On iPhone, restorePurchases() can
    // pop up an Apple ID sign-in at app launch (Apple wants restore to be
    // user-initiated - the paywall's "Restore purchase" button), and a
    // dismissed prompt surfaces as a "cancelled" purchase. Renewals still
    // arrive on their own, and the server check (_refreshEntitlement)
    // keeps premium up to date.
    if (Platform.isIOS) {
      await _finishStaleIosTransactions();
      return;
    }
    try {
      // This will trigger the purchase stream with existing purchases
      await _inAppPurchase.restorePurchases();
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Error checking existing purchases: $e');
      }
    }
  }

  // Additional methods needed by main.dart
  Future<void> checkSubscriptionStatus() async {
    try {
      if (kDebugMode) {
        appLog('SubscriptionService: Checking subscription status...');
      }
      await _checkExistingPurchases();
      await _refreshEntitlement();
      await _syncWithFirestore();
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Error checking subscription status: $e');
      }
    }
  }

  Future<bool> isPremiumActive() async {
    return await PremiumStatus.isPremium();
  }

  Future<Map<String, dynamic>> getSubscriptionInfo() async {
    try {
      // First try to get from Firestore if user is authenticated
      if (_auth.currentUser != null) {
        final firestoreData = await _getSubscriptionFromFirestore();
        if (firestoreData != null) {
          return firestoreData;
        }
      }
      
      // Fallback to local storage
      final prefs = await SharedPreferences.getInstance();
      final isPremium = prefs.getBool('is_premium') ?? false;
      final productId = prefs.getString('premium_product_id');
      final purchaseDate = prefs.getInt('purchase_date');
      
      return {
        'isPremium': isPremium,
        'productId': productId,
        'purchaseDate': purchaseDate != null ? DateTime.fromMillisecondsSinceEpoch(purchaseDate) : null,
      };
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Error getting subscription info: $e');
      }
      return {
        'isPremium': false,
        'productId': null,
        'purchaseDate': null,
      };
    }
  }

  // Firestore Integration Methods

  Future<void> _syncWithFirestore() async {
    final user = _auth.currentUser;
    if (user == null) {
      if (kDebugMode) {
        appLog('SubscriptionService: No authenticated user, skipping Firestore sync');
      }
      return;
    }

    try {
      // Get local subscription data
      final prefs = await SharedPreferences.getInstance();
      final localIsPremium = prefs.getBool('is_premium') ?? false;
      
      // Get Firestore subscription data
      final firestoreData = await _getSubscriptionFromFirestore();
      
      if (firestoreData != null) {
        final firestoreIsPremium = firestoreData['isPremium'] ?? false;
        
        // If Firestore has more recent data, update local storage
        if (firestoreIsPremium != localIsPremium) {
          await _updateLocalFromFirestore(firestoreData);
          onPremiumStatusChanged?.call(firestoreIsPremium);
        }
      } else if (localIsPremium) {
        // Premium on the phone but nothing verified by the server: don't
        // trust it. A real purchase is re-verified by restorePurchases.
        await prefs.setBool('is_premium', false);
      }
      
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Error syncing with Firestore: $e');
      }
    }
  }

  Future<Map<String, dynamic>?> _getSubscriptionFromFirestore() async {
    final user = _auth.currentUser;
    if (user == null) return null;

    try {
      final doc = await _firestore
          .collection('users')
          .doc(user.uid)
          .collection('subscriptions')
          .doc('current')
          .get();

      if (doc.exists && doc.data() != null) {
        final data = doc.data()!;
        return {
          'isPremium': data['isPremium'] ?? false,
          'productId': data['productId'],
          'purchaseId': data['purchaseId'],
          'purchaseDate': data['purchaseDate'] != null 
              ? (data['purchaseDate'] as Timestamp).toDate() 
              : null,
          'platform': data['platform'],
          'isActive': data['isActive'] ?? false,
          'expiryDate': data['expiryDate'] != null 
              ? (data['expiryDate'] as Timestamp).toDate() 
              : null,
        };
      }
      
      return null;
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Error getting subscription from Firestore: $e');
      }
      return null;
    }
  }


  Future<void> _updateLocalFromFirestore(Map<String, dynamic> firestoreData) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      await prefs.setBool('is_premium', firestoreData['isPremium'] ?? false);
      
      if (firestoreData['productId'] != null) {
        await prefs.setString('premium_product_id', firestoreData['productId']);
      }
      
      if (firestoreData['purchaseId'] != null) {
        await prefs.setString('purchase_id', firestoreData['purchaseId']);
      }
      
      if (firestoreData['purchaseDate'] != null) {
        await prefs.setInt('purchase_date', 
            (firestoreData['purchaseDate'] as DateTime).millisecondsSinceEpoch);
      }
      
      if (kDebugMode) {
        appLog('SubscriptionService: Local storage updated from Firestore');
      }
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Error updating local from Firestore: $e');
      }
    }
  }


  void _onPurchaseUpdate(List<PurchaseDetails> purchaseDetailsList) async {
    for (final PurchaseDetails purchaseDetails in purchaseDetailsList) {
      if (kDebugMode) {
        appLog('SubscriptionService: Processing purchase: ${purchaseDetails.productID}, Status: ${purchaseDetails.status}');
      }
      
      await _handlePurchase(purchaseDetails);
    }
  }

  Future<void> _handlePurchase(PurchaseDetails purchaseDetails) async {
    if (purchaseDetails.status == PurchaseStatus.purchased ||
        purchaseDetails.status == PurchaseStatus.restored) {
      
      // iOS restore returns old transactions too - ignore ones whose
      // period has already ended (renewals arrive as new transactions).
      final iosExpiry = _iosExpiryFor(purchaseDetails);
      if (iosExpiry != null && iosExpiry.isBefore(DateTime.now())) {
        if (purchaseDetails.pendingCompletePurchase) {
          await _inAppPurchase.completePurchase(purchaseDetails);
        }
        return;
      }

      // Verify purchase on your server here if needed
      bool isValid = await _verifyPurchase(purchaseDetails);
      
      if (isValid) {
        await _activatePremium(purchaseDetails);
        onPurchaseSuccess?.call();
        onPremiumStatusChanged?.call(true);
        _events.add(const SubscriptionEvent(SubscriptionEventType.success));
        Analytics.setPremium(true);
        if (purchaseDetails.status == PurchaseStatus.purchased) {
          Analytics.subscribed(purchaseDetails.productID);
        }
        
        if (kDebugMode) {
          appLog('SubscriptionService: Purchase successful for ${purchaseDetails.productID}');
        }
      } else {
        onPurchaseError?.call('Purchase verification failed');
        _events.add(SubscriptionEvent(SubscriptionEventType.error,
            Platform.isIOS
            ? "The App Store couldn't confirm this payment. Tap Restore purchase."
            : "Google Play couldn't confirm this payment. Tap Restore purchase."));
      }
      
    } else if (purchaseDetails.status == PurchaseStatus.error) {
      final error = purchaseDetails.error;
      final errorMessage = error?.message ?? 'Unknown purchase error';
      
      if (kDebugMode) {
        appLog('SubscriptionService: Purchase error: $errorMessage');
      }
      
      onPurchaseError?.call(errorMessage);
      _events.add(SubscriptionEvent(SubscriptionEventType.error, errorMessage));
      
    } else if (purchaseDetails.status == PurchaseStatus.pending) {
      _events.add(const SubscriptionEvent(SubscriptionEventType.pending));

    } else if (purchaseDetails.status == PurchaseStatus.canceled) {
      if (kDebugMode) {
        appLog('SubscriptionService: Purchase cancelled by user');
      }
      onPurchaseError?.call('Purchase cancelled');
      _events.add(const SubscriptionEvent(SubscriptionEventType.cancelled));
    }

    if (purchaseDetails.pendingCompletePurchase) {
      await _inAppPurchase.completePurchase(purchaseDetails);
      if (kDebugMode) {
        appLog('SubscriptionService: Purchase completed');
      }
    }
  }

  Future<bool> _verifyPurchase(PurchaseDetails purchaseDetails) async {
    // For basic implementation, we'll accept all purchases from the store
    // In production, you should verify the purchase on your backend server
    
    if (kDebugMode) {
      appLog('SubscriptionService: Verifying purchase ${purchaseDetails.productID}');
    }
    
    try {
      if (!_kEntitlementProductIds.contains(purchaseDetails.productID)) {
        return false;
      }
      // The server checks with Google Play / the App Store and is the only
      // thing that can mark this account Premium.
      final res = await CloudFunctionService.verifySubscription(
        platform: Platform.isIOS ? 'ios' : 'android',
        purchaseToken: Platform.isIOS ? null : purchaseDetails.verificationData.serverVerificationData,
        transactionId: Platform.isIOS ? purchaseDetails.purchaseID : null,
      );
      return res['active'] == true;
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Purchase verification error: $e');
      }
      return false;
    }
  }

  Future<void> _activatePremium(PurchaseDetails purchaseDetails) async {
    try {
      final subscriptionData = {
        'isPremium': true,
        'productId': purchaseDetails.productID,
        'purchaseId': purchaseDetails.purchaseID ?? '',
        'purchaseDate': DateTime.now(),
        'isActive': true,
        if (_iosExpiryFor(purchaseDetails) != null)
          'expiryDate': _iosExpiryFor(purchaseDetails),
      };

      // Save to local storage first
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('is_premium', true);
      await prefs.setString('premium_product_id', purchaseDetails.productID);
      await prefs.setString('purchase_id', purchaseDetails.purchaseID ?? '');
      await prefs.setInt('purchase_date', DateTime.now().millisecondsSinceEpoch);

      // Firestore is written by the server (verifySubscription), not here.
      if (kDebugMode) appLog('SubscriptionService: verified $subscriptionData');
      
      if (kDebugMode) {
        appLog('SubscriptionService: Premium activated for product ${purchaseDetails.productID}');
      }
      
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Error activating premium: $e');
      }
      rethrow;
    }
  }

  /// Asks Google Play which subscriptions are active right now. Play only
  /// returns subscriptions that are still paid up (including grace period),
  /// so if none of ours come back the user cancelled and it has run out.
  /// Fails open: if Play can't be reached, nothing is changed.
  /// iOS: end of the paid period for this transaction, with a 2-day buffer
  /// for Apple's billing retries. Null on Android or if the date is unknown.
  DateTime? _iosExpiryFor(PurchaseDetails p) {
    if (!Platform.isIOS) return null;
    final ms = int.tryParse(p.transactionDate ?? '');
    if (ms == null) return null;
    final start = DateTime.fromMillisecondsSinceEpoch(ms);
    final days = p.productID == iosAnnualProductId ? 366 : 31;
    return start.add(Duration(days: days + 2));
  }


  /// Re-checks the subscription with the store via the server, catching
  /// renewals, cancellations and refunds. Fails open on network errors.
  Future<void> _refreshEntitlement() async {
    if (_auth.currentUser == null) return;
    try {
      final current = await _getSubscriptionFromFirestore();
      if (current == null) return;
      final res = await CloudFunctionService.verifySubscription(
          platform: current['platform'] == 'ios' ? 'ios' : 'android');
      final active = res['active'] == true;
      final prefs = await SharedPreferences.getInstance();
      final was = prefs.getBool('is_premium') ?? false;
      await prefs.setBool('is_premium', active);
      Analytics.setPremium(active);
      if (was != active) onPremiumStatusChanged?.call(active);
    } catch (e) {
      if (kDebugMode) appLog('SubscriptionService: server refresh failed (kept as is): $e');
    }
  }

  // Old on-device check, kept for reference. The server check above
  // replaces it on both platforms.
  // ignore: unused_element
  Future<void> _refreshEntitlementOnDevice() async {
    if (!Platform.isAndroid || !_isAvailable) return;

    try {
      final addition = _inAppPurchase
          .getPlatformAddition<InAppPurchaseAndroidPlatformAddition>();
      final response = await addition.queryPastPurchases();

      if (response.error != null) {
        if (kDebugMode) {
          appLog('SubscriptionService: Could not query Play purchases '
              '(${response.error!.message}) - leaving premium unchanged');
        }
        return;
      }

      final hasActiveSubscription = response.pastPurchases.any((p) =>
          _kEntitlementProductIds.contains(p.productID) &&
          p.billingClientPurchase.purchaseState == PurchaseStateWrapper.purchased);

      final prefs = await SharedPreferences.getInstance();
      final wasPremium = prefs.getBool('is_premium') ?? false;
      final firestoreData = await _getSubscriptionFromFirestore();
      final firestorePremium = (firestoreData?['isPremium'] ?? false) == true &&
          (firestoreData?['isActive'] ?? false) == true;

      // Don't touch premium that was bought on an iPhone.
      final boughtOnIos = firestoreData?['platform'] == 'ios';

      if (!hasActiveSubscription && !boughtOnIos && (wasPremium || firestorePremium)) {
        await _deactivatePremium();
        onPremiumStatusChanged?.call(false);
        if (kDebugMode) {
          appLog('SubscriptionService: No active subscription on Play - premium switched off');
        }
      }
    } catch (e) {
      if (kDebugMode) {
        appLog('SubscriptionService: Error refreshing entitlement: $e');
      }
    }
  }

  Future<void> _deactivatePremium() async {
    // Only the local flag - the server owns the Firestore record.
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('is_premium', false);
  }

  // Method to handle user authentication changes
  Future<void> onUserAuthChanged(User? user) async {
    if (user != null) {
      // User signed in - sync with Firestore
      await _syncWithFirestore();
    } else {
      // User signed out - optionally clear local data or keep it
      if (kDebugMode) {
        appLog('SubscriptionService: User signed out');
      }
    }
  }

  // Method to manually sync subscription status
  Future<void> syncSubscriptionStatus() async {
    await _syncWithFirestore();
  }

  void _updateStreamOnDone() {
    if (kDebugMode) {
      appLog('SubscriptionService: Purchase stream closed');
    }
  }

  void _updateStreamOnError(dynamic error) {
    if (kDebugMode) {
      appLog('SubscriptionService: Purchase stream error: $error');
    }
    onPurchaseError?.call('Purchase stream error: $error');
  }

  void dispose() {
    if (Platform.isIOS) {
      final InAppPurchaseStoreKitPlatformAddition iosPlatformAddition =
          _inAppPurchase.getPlatformAddition<InAppPurchaseStoreKitPlatformAddition>();
      iosPlatformAddition.setDelegate(null);
    }
    if (_listening) {
      _subscription.cancel();
      _listening = false;
    }
  }
}

enum SubscriptionEventType { success, cancelled, pending, error }

class SubscriptionEvent {
  final SubscriptionEventType type;
  final String? message;
  const SubscriptionEvent(this.type, [this.message]);
}

// Enhanced Premium status utility class with Firestore support
class PremiumStatus {
  static final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  static final FirebaseAuth _auth = FirebaseAuth.instance;

  static Future<bool> isPremium() async {
    try {
      // First try Firestore if user is authenticated
      final user = _auth.currentUser;
      if (user != null) {
        final doc = await _firestore
            .collection('users')
            .doc(user.uid)
            .collection('subscriptions')
            .doc('current')
            .get();

        if (!doc.exists || doc.data() == null) {
          return false; // signed in, nothing verified by the server
        }
        {
          final data = doc.data()!;
          if (data['verifiedBy'] != 'server') return false;
          final isPremium = data['isPremium'] ?? false;
          final isActive = data['isActive'] ?? false;
          
          // Check if subscription is still active (if expiry date exists)
          if (data['expiryDate'] != null) {
            final expiryDate = (data['expiryDate'] as Timestamp).toDate();
            if (DateTime.now().isAfter(expiryDate)) {
              return false; // Subscription expired
            }
          }
          
          return isPremium && isActive;
        }
      }
      
      // Fallback to local storage
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool('is_premium') ?? false;
    } catch (e) {
      if (kDebugMode) {
        appLog('PremiumStatus: Error checking premium status: $e');
      }
      // Fallback to local storage on error
      try {
        final prefs = await SharedPreferences.getInstance();
        return prefs.getBool('is_premium') ?? false;
      } catch (localError) {
        return false;
      }
    }
  }

  static Future<String?> getPremiumProductId() async {
    try {
      // First try Firestore if user is authenticated
      final user = _auth.currentUser;
      if (user != null) {
        final doc = await _firestore
            .collection('users')
            .doc(user.uid)
            .collection('subscriptions')
            .doc('current')
            .get();

        if (doc.exists && doc.data() != null) {
          return doc.data()!['productId'] as String?;
        }
      }
      
      // Fallback to local storage
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString('premium_product_id');
    } catch (e) {
      if (kDebugMode) {
        appLog('PremiumStatus: Error getting premium product ID: $e');
      }
      return null;
    }
  }

  static Future<void> clearPremiumStatus() async {
    try {
      // Clear from Firestore if user is authenticated
      final user = _auth.currentUser;
      if (user != null) {
        await _firestore
            .collection('users')
            .doc(user.uid)
            .collection('subscriptions')
            .doc('current')
            .update({
          'isPremium': false,
          'isActive': false,
          'lastUpdated': FieldValue.serverTimestamp(),
        });
      }
      
      // Clear from local storage
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('is_premium');
      await prefs.remove('premium_product_id');
      await prefs.remove('purchase_id');
      await prefs.remove('purchase_date');
    } catch (e) {
      if (kDebugMode) {
        appLog('PremiumStatus: Error clearing premium status: $e');
      }
    }
  }

  // Get subscription history from Firestore
  static Future<List<Map<String, dynamic>>> getSubscriptionHistory() async {
    try {
      final user = _auth.currentUser;
      if (user == null) return [];

      final querySnapshot = await _firestore
          .collection('users')
          .doc(user.uid)
          .collection('purchase_history')
          .orderBy('createdAt', descending: true)
          .get();

      return querySnapshot.docs.map((doc) {
        final data = doc.data();
        return {
          'id': doc.id,
          'productId': data['productId'],
          'purchaseId': data['purchaseId'],
          'purchaseDate': data['purchaseDate'] != null 
              ? (data['purchaseDate'] as Timestamp).toDate()
              : null,
          'platform': data['platform'],
          'createdAt': data['createdAt'] != null 
              ? (data['createdAt'] as Timestamp).toDate()
              : null,
        };
      }).toList();
    } catch (e) {
      if (kDebugMode) {
        appLog('PremiumStatus: Error getting subscription history: $e');
      }
      return [];
    }
  }
}

// iOS payment queue delegate for handling transactions
class ExamplePaymentQueueDelegate implements SKPaymentQueueDelegateWrapper {
  @override
  bool shouldContinueTransaction(
      SKPaymentTransactionWrapper transaction, SKStorefrontWrapper storefront) {
    return true;
  }

  @override
  bool shouldShowPriceConsent() {
    return false;
  }
}
