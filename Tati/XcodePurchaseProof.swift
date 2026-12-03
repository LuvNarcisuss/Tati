#if DEBUG && targetEnvironment(simulator)
import CryptoKit
import Foundation
import Security
import StoreKit

@MainActor
enum XcodePurchaseProof {
  enum TransactionSource {
    case xcode([String: String])
    case appStore
    case unknown
  }

  private static let bundleID = "app.tati.travel"
  private static let keyQuery: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: "app.tati.travel.xcode-purchase-signing",
    kSecAttrAccount as String: "device-v1",
  ]

  private static func signingKey() throws -> P256.Signing.PrivateKey {
    var query = keyQuery
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecSuccess, let data = item as? Data {
      return try P256.Signing.PrivateKey(rawRepresentation: data)
    }
    guard status == errSecItemNotFound else { throw Issue.message("Device verification is unavailable.") }
    let key = P256.Signing.PrivateKey()
    var record = keyQuery
    record[kSecValueData as String] = key.rawRepresentation
    record[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    guard SecItemAdd(record as CFDictionary, nil) == errSecSuccess else {
      throw Issue.message("Device verification could not be set up.")
    }
    return key
  }

  @discardableResult
  static func prepareDevice() throws -> String {
    let key = try signingKey()
    let directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
      .appendingPathComponent("TatiQA", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appendingPathComponent("WalletPublicKey.txt")
    let publicKey = key.publicKey.x963Representation.base64EncodedString()
    let contents = Data(publicKey.utf8)
    if (try? Data(contentsOf: file)) != contents { try contents.write(to: file, options: .atomic) }
    return publicKey
  }

  /// Only StoreKit-verified, unfinished Xcode purchases can be signed by this device.
  static func source(for id: String, productID: String, owner: UUID) async throws -> TransactionSource {
    for await result in StoreKit.Transaction.unfinished {
      guard case .verified(let purchase) = result, String(purchase.id) == id else { continue }
      guard purchase.environment == .xcode else { return .appStore }
      guard purchase.appAccountToken == owner else { throw CancellationError() }
      guard Bundle.main.bundleIdentifier == bundleID, purchase.appBundleID == bundleID,
            purchase.productID == productID, purchase.productType == .consumable,
            purchase.ownershipType == .purchased, purchase.purchasedQuantity == 1,
            purchase.revocationDate == nil else {
        throw Issue.message("This purchase could not be verified.")
      }
      let formatter = ISO8601DateFormatter()
      formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      let date = formatter.string(from: purchase.purchaseDate)
      let message = ["tati-xcode-purchase-v1", bundleID, owner.key, productID, id, date].joined(separator: "\n")
      let signature = try signingKey().signature(for: Data(message.utf8))
      return .xcode(["environment": "xcode", "productID": productID, "transactionID": id,
                     "purchasedAt": date, "signature": signature.rawRepresentation.base64EncodedString()])
    }
    return .unknown
  }
}
#endif
