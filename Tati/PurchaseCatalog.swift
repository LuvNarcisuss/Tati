import OSLog
import StoreKit
import SwiftUI

private enum PurchaseEnvironment: String, Decodable {
  case production = "Production"
  case sandbox = "Sandbox"
  case xcode = "Xcode"
}

struct DiamondWallet: Decodable {
  struct Activity: Decodable, Identifiable {
    let id: UUID
    let delta: Int
    let created_at: String

    var date: Date? {
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      return formatter.date(from: created_at) ?? ISO8601DateFormatter().date(from: created_at)
    }
  }
  let balance: Int
  let activity: [Activity]
}

@MainActor
final class PurchaseCatalog: NSObject, ObservableObject, SKProductsRequestDelegate, SKPaymentTransactionObserver {
  enum Availability: Equatable { case idle, loading, ready, partial, unavailable, failed, timedOut }

  static let shared = PurchaseCatalog()
  private static let log = Logger(subsystem: "app.tati.travel", category: "StoreCatalog")

  let tiers: [RechargeTier]
  @Published private(set) var products: [String: SKProduct] = [:]
  @Published private(set) var availability: Availability = .idle
  @Published private(set) var checkoutBusy = false
  @Published private(set) var wallet: DiamondWallet?

  private weak var store: TravelStore?
  private var walletOwner: UUID?
  private var walletRead = UUID()
  private var lookup: SKProductsRequest?
  private var lookupTimeout: Task<Void, Never>?
  private let receiptReader = PurchaseReceiptReader()
  private var preflight: UUID?
  private var submittedPayment: SKPayment?
  private var verifying = Set<String>()
  private var finishing = Set<String>()
  private var reported = Set<String>()
  private var deferred = Set<ObjectIdentifier>()

  override init() {
    let url = Bundle.main.url(forResource: "RechargeTiers", withExtension: "json")
    tiers = url.flatMap { try? Data(contentsOf: $0) }
      .flatMap { try? JSONDecoder().decode([RechargeTier].self, from: $0) } ?? []
    super.init()
  }

  func attach(_ store: TravelStore) {
    if self.store == nil {
      #if DEBUG && targetEnvironment(simulator)
      prepareQADevice()
      #endif
      self.store = store
      SKPaymentQueue.default().add(self)
    }
    retry()
  }

  func retry(userInitiated: Bool = false) {
    if walletOwner != store?.me {
      walletOwner = store?.me
      wallet = nil
      walletRead = UUID()
      preflight = nil
      reported.removeAll()
    }
    if userInitiated { reported.removeAll() }
    syncBusy()
    for transaction in SKPaymentQueue.default().transactions where transaction.transactionState == .purchased {
      verify(transaction)
    }
  }

  func loadWallet() async throws {
    guard let store, let owner = store.me, owner == walletOwner else { return }
    let read = UUID()
    walletRead = read
    #if DEBUG && targetEnvironment(simulator)
    prepareQADevice()
    #endif
    let updated = try await store.api.diamondWallet()
    guard store.me == owner, walletRead == read else { return }
    wallet = updated
  }

  #if DEBUG && targetEnvironment(simulator)
  private func prepareQADevice() {
    do { try XcodePurchaseProof.prepareDevice() }
    catch { Self.log.error("Could not prepare the QA device for purchase verification.") }
  }
  #endif

  func refreshProducts() {
    guard lookup == nil else { return }
    products = [:]
    let ids = Set(tiers.map(\.productID))
    guard !ids.isEmpty else { availability = .unavailable; return }
    availability = .loading
    let request = SKProductsRequest(productIdentifiers: ids)
    lookup = request
    request.delegate = self
    request.start()
    lookupTimeout = Task {
      try? await Task.sleep(for: .seconds(20))
      guard !Task.isCancelled, lookup === request else { return }
      lookup = nil
      request.cancel()
      Self.log.error("StoreKit product request timed out.")
      availability = .timedOut
    }
  }

  nonisolated func productsRequest(_ request: SKProductsRequest, didReceive response: SKProductsResponse) {
    Task { @MainActor in
      guard lookup === request else { return }
      lookupTimeout?.cancel()
      lookup = nil
      let invalid = Set(response.invalidProductIdentifiers)
      let eligible = Set(tiers.map(\.productID)).subtracting(invalid)
      let offers = response.products.filter { eligible.contains($0.productIdentifier) && price($0) != nil }
      products = Dictionary(offers.map { ($0.productIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
      Self.log.info("StoreKit returned \(offers.count) offers. Invalid product IDs: \(invalid.sorted().joined(separator: ","), privacy: .public)")
      if products.isEmpty { availability = .unavailable }
      else { availability = products.count == tiers.count ? .ready : .partial }
    }
  }

  nonisolated func request(_ request: SKRequest, didFailWithError error: Error) {
    Task { @MainActor in
      guard lookup === request else { return }
      lookupTimeout?.cancel()
      lookup = nil
      let failure = error as NSError
      Self.log.error("StoreKit catalog failure: \(failure.domain, privacy: .public) (\(failure.code)).")
      availability = .failed
    }
  }

  func price(_ product: SKProduct) -> String? {
    let formatter = NumberFormatter()
    formatter.numberStyle = .currency
    formatter.locale = product.priceLocale
    return formatter.string(from: product.price)
  }

  func confirm(_ tier: RechargeTier) {
    guard let store, let owner = store.me, !checkoutBusy,
          let product = products[tier.productID], let offer = price(product) else { return }
    guard SKPaymentQueue.canMakePayments() else {
      Notices.show("Purchases unavailable", "Check purchase permissions on this device.")
      return
    }
    Notices.show("Buy \(tier.diamonds.formatted()) Diamonds?", "Price: \(offer)", choices: [
      .init(title: "Cancel", style: .cancel),
      .init(title: "Continue") { self.enqueue(tier, product: product, owner: owner) }
    ])
  }

  private func enqueue(_ tier: RechargeTier, product: SKProduct, owner: UUID) {
    guard let store, store.me == owner, !checkoutBusy else { return }
    let token = UUID()
    preflight = token
    syncBusy()
    Task {
      defer {
        if preflight == token { preflight = nil }
        syncBusy()
      }
      do {
        try await checkHostedTier(tier, store: store)
        try await checkTestPurchase(store: store)
        guard store.me == owner, preflight == token else { return }
        guard products[tier.productID] === product, SKPaymentQueue.canMakePayments() else {
          throw Issue.message("This offer has changed. Refresh your wallet and try again.")
        }
        guard !hasQueuedPayment(for: owner) else { return }
        let payment = SKMutablePayment(product: product)
        payment.applicationUsername = owner.key
        payment.quantity = 1
        submittedPayment = payment
        SKPaymentQueue.default().add(payment)
      } catch { if store.me == owner { Notices.error(error) } }
    }
  }

  private func verifiedStoreEnvironment() async -> AppStore.Environment? {
    guard let result = try? await AppTransaction.shared, case .verified(let app) = result,
          app.bundleID == Bundle.main.bundleIdentifier else { return nil }
    return app.environment
  }

  private func testPurchaseFields() async throws -> [String: String]? {
    let environment = await verifiedStoreEnvironment()
    #if DEBUG && targetEnvironment(simulator)
    let expectsXcode = ProcessInfo.processInfo.environment["TATI_XCODE_STORE"] == "1"
    if expectsXcode || environment == .xcode {
      if let environment, environment != .xcode {
        throw Issue.message("The configured store is unavailable. Open the app from Xcode and try again.")
      }
      return ["action": "checkTestPurchase", "environment": "xcode", "publicKey": try XcodePurchaseProof.prepareDevice()]
    }
    #endif
    if environment == .xcode { throw Issue.message("Purchases are unavailable in this store configuration.") }
    guard environment == .sandbox || Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
    else { return nil }
    return ["action": "checkTestPurchase", "environment": "sandbox"]
  }

  private func checkTestPurchase(store: TravelStore) async throws {
    struct Eligibility: Decodable { let eligible: Bool }
    guard let fields = try await testPurchaseFields() else { return }
    let data = try await store.api.request("functions/v1/diamond-receipt", "POST", json: fields)
    guard try JSONDecoder().decode(Eligibility.self, from: data).eligible else {
      throw Issue.message("Purchases are unavailable for this account in this store.")
    }
  }

  private func checkHostedTier(_ tier: RechargeTier, store: TravelStore) async throws {
    struct Package: Decodable { let diamonds: Int }
    let rows: [Package] = try await store.api.list("recharge_tiers", query: [
      "select": "diamonds", "product_id": "eq." + tier.productID
    ])
    guard rows.count == 1, rows.first?.diamonds == tier.diamonds else {
      throw Issue.message("This offer has changed. Refresh your wallet and try again.")
    }
  }

  private func belongs(_ transaction: SKPaymentTransaction, to owner: UUID) -> Bool {
    guard let account = transaction.payment.applicationUsername else { return true }
    return UUID(uuidString: account) == owner
  }

  private func acknowledgeSubmission(_ transaction: SKPaymentTransaction) {
    guard let submittedPayment, transaction.payment.productIdentifier == submittedPayment.productIdentifier,
          transaction.payment.applicationUsername == nil ||
          transaction.payment.applicationUsername == submittedPayment.applicationUsername else { return }
    self.submittedPayment = nil
  }

  private func hasQueuedPayment(for owner: UUID) -> Bool {
    SKPaymentQueue.default().transactions.contains { belongs($0, to: owner) }
  }

  private func syncBusy() {
    guard let owner = store?.me else { checkoutBusy = false; return }
    checkoutBusy = preflight != nil || submittedPayment?.applicationUsername == owner.key || hasQueuedPayment(for: owner)
  }

  nonisolated func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
    Task { @MainActor in
      for transaction in transactions {
        acknowledgeSubmission(transaction)
        let current = store?.me.map { belongs(transaction, to: $0) } ?? false
        switch transaction.transactionState {
        case .purchasing: break
        case .purchased: verify(transaction)
        case .failed:
          if current {
            if (transaction.error as? SKError)?.code == .paymentCancelled {
              Notices.show("Purchase canceled")
            } else {
              Notices.show("Purchase unsuccessful", "Please try again.")
            }
          }
          queue.finishTransaction(transaction)
        case .deferred:
          if current && deferred.insert(ObjectIdentifier(transaction)).inserted {
            Notices.show("Purchase pending", "Your Diamonds will be added after approval and verification.")
          }
        case .restored: queue.finishTransaction(transaction)
        @unknown default: break
        }
      }
      syncBusy()
    }
  }

  nonisolated func paymentQueue(_ queue: SKPaymentQueue, removedTransactions transactions: [SKPaymentTransaction]) {
    Task { @MainActor in
      for transaction in transactions {
        acknowledgeSubmission(transaction)
        deferred.remove(ObjectIdentifier(transaction))
        if let id = transaction.transactionIdentifier { finishing.remove(id); reported.remove(id) }
      }
      syncBusy()
    }
  }

  private func finishVerified(_ transaction: SKPaymentTransaction, id: String, store: TravelStore) {
    finishing.insert(id)
    SKPaymentQueue.default().finishTransaction(transaction)
    if store.path.last == .wallet {
      Notices.show("Purchase recorded", "You can view it in Recent activity.")
    }
  }

  private struct Acknowledgement: Decodable {
    let transaction: String
    let credited: Bool
    let product: String?
    let environment: PurchaseEnvironment?
    let refreshReceipt: Bool?
  }

  private func verify(_ transaction: SKPaymentTransaction) {
    guard let store, let owner = store.me, belongs(transaction, to: owner),
          let id = transaction.transactionIdentifier, !finishing.contains(id),
          verifying.insert(id).inserted else { return }
    let product = transaction.payment.productIdentifier
    Task {
      defer { verifying.remove(id) }
      var credited = false
      do {
        guard transaction.payment.quantity == 1, tiers.contains(where: { $0.productID == product }) else {
          throw Issue.message("This purchase needs reconciliation.")
        }
        let acknowledgement = try await verifyReceipt(id: id, product: product, owner: owner, store: store)
        guard store.me == owner else { return }
        guard acknowledgement.transaction == id, acknowledgement.product == product, acknowledgement.credited else {
          throw Issue.message("This purchase is awaiting verification.")
        }
        credited = true
        try await loadWallet()
        guard store.me == owner else { return }
        finishVerified(transaction, id: id, store: store)
      } catch is CancellationError {
        return
      } catch {
        guard store.me == owner, reported.insert(id).inserted else { return }
        let reason = (error as? Issue)?.errorDescription ?? "Open your wallet or pull to refresh to retry."
        Notices.show(credited ? "Purchase recorded" : "Purchase awaiting verification",
                     credited ? "Pull to refresh your wallet balance." : reason)
      }
    }
  }

  private func verifyReceipt(id: String, product: String, owner: UUID, store: TravelStore) async throws -> Acknowledgement {
    @MainActor func submit(_ fields: [String: String]) async throws -> Acknowledgement {
      guard store.me == owner else { throw CancellationError() }
      let data = try await store.api.request("functions/v1/diamond-receipt", "POST", json: fields)
      return try JSONDecoder().decode(Acknowledgement.self, from: data)
    }
    #if DEBUG && targetEnvironment(simulator)
    switch try await XcodePurchaseProof.source(for: id, productID: product, owner: owner) {
    case .xcode(let fields):
      let result = try await submit(fields)
      guard result.environment == .xcode else { throw Issue.message("This purchase is awaiting verification.") }
      return result
    case .unknown:
      if await verifiedStoreEnvironment() == .xcode {
        throw Issue.message("This purchase is awaiting verification. Open your wallet to retry.")
      }
    case .appStore: break
    }
    #endif
    func appleFields(_ receipt: Data) -> [String: String] {
      ["receipt": receipt.base64EncodedString(), "transaction": id, "product": product]
    }
    var result = try await submit(appleFields(receiptReader.read()))
    if result.transaction == id, result.refreshReceipt == true {
      result = try await submit(appleFields(receiptReader.read(forceRefresh: true)))
    }
    guard result.environment == .production || result.environment == .sandbox else {
      throw Issue.message("This purchase is awaiting verification.")
    }
    return result
  }
}

@MainActor
private final class PurchaseReceiptReader: NSObject, SKRequestDelegate {
  private var active: SKReceiptRefreshRequest?
  private var waiters: [CheckedContinuation<Data, Error>] = []
  private var timeout: Task<Void, Never>?

  private func file() -> Data? {
    guard let url = Bundle.main.appStoreReceiptURL, let data = try? Data(contentsOf: url),
          !data.isEmpty else { return nil }
    return data
  }

  func read(forceRefresh: Bool = false) async throws -> Data {
    if !forceRefresh, let data = file() { return data }
    return try await withCheckedThrowingContinuation { continuation in
      waiters.append(continuation)
      guard active == nil else { return }
      let request = SKReceiptRefreshRequest()
      active = request
      request.delegate = self
      request.start()
      timeout = Task {
        try? await Task.sleep(for: .seconds(30))
        guard !Task.isCancelled, active === request else { return }
        request.cancel()
        finish(request, error: Issue.message("The receipt refresh timed out."))
      }
    }
  }

  nonisolated func requestDidFinish(_ request: SKRequest) {
    Task { @MainActor in finish(request, error: nil) }
  }
  nonisolated func request(_ request: SKRequest, didFailWithError error: Error) {
    Task { @MainActor in finish(request, error: error) }
  }

  private func finish(_ request: SKRequest, error: Error?) {
    guard active === request else { return }
    active = nil
    timeout?.cancel()
    let pending = waiters
    waiters.removeAll()
    let data = file()
    for waiter in pending {
      if let error { waiter.resume(throwing: error) }
      else if let data { waiter.resume(returning: data) }
      else { waiter.resume(throwing: Issue.message("The App Store receipt is unavailable.")) }
    }
  }
}
