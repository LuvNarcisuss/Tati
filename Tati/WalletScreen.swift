import StoreKit
import SwiftUI

struct WalletScreen: View {
  @EnvironmentObject private var store: TravelStore
  @Environment(\.dismiss) private var dismiss
  @ObservedObject private var catalog = PurchaseCatalog.shared
  @State private var selected: Int?
  @State private var showingActivity = false
  @ScaledMetric(relativeTo: .body) private var rowHeight: CGFloat = 80

  private var selectedTier: RechargeTier? {
    catalog.tiers.first { $0.slot == selected && catalog.products[$0.productID] != nil }
  }

  var body: some View {
    VStack(spacing: 0) {
      Text("Recharge")
        .font(.headline)
        .accessibilityAddTraits(.isHeader)
        .frame(maxWidth: .infinity, minHeight: 44)
        .overlay(alignment: .leading) {
          IconButton(art: "walletBack", label: "Back", size: 24) { dismiss() }
            .padding(.leading, 9)
        }

      ScrollView {
        VStack(spacing: 0) {
          balanceCard
            .padding(.horizontal, 13)
            .padding(.top, 29)
          Text("Use Diamonds for AI trip plans.")
            .font(.footnote)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
            .padding(.top, 9)
            .padding(.bottom, 14)

          LazyVStack(spacing: 10) {
            ForEach(catalog.tiers) { tier in offerRow(tier) }
            Button("Recent activity") { showingActivity = true }
              .font(.subheadline.weight(.medium))
              .frame(minHeight: 44)
              .disabled(catalog.wallet == nil)
          }
          .padding(.horizontal, 22)
          .padding(.top, 19)
          .padding(.bottom, 6)
          .background(.white, in: UnevenRoundedRectangle(topLeadingRadius: 21, topTrailingRadius: 21))
        }
      }
      .refreshable { await reload() }

      Button {
        if let tier = selectedTier { store.requireAccount { catalog.confirm(tier) } }
      } label: {
        HStack(spacing: 10) {
          if catalog.checkoutBusy { ProgressView().tint(.white) }
          Text(catalog.checkoutBusy ? "Purchase in progress" : "Buy")
            .font(.headline)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 60)
        .background(.black, in: Capsule())
      }
      .buttonStyle(.plain)
      .disabled(selectedTier == nil || catalog.checkoutBusy)
      .accessibilityIdentifier("wallet.continue")
      .padding(.horizontal, 19)
      .padding(.vertical, 8)
      .background(Color.white.ignoresSafeArea(edges: .bottom))
    }
    .toolbar(.hidden, for: .navigationBar)
    .sheet(isPresented: $showingActivity) { activitySheet }
    .task(id: store.me) { await reload() }
    .onChange(of: catalog.availability) { _, state in
      switch state {
      case .ready, .partial:
        if selectedTier == nil {
          selected = catalog.tiers.first { catalog.products[$0.productID] != nil }?.slot
        }
        if state == .partial {
          Notices.show("Some packages are unavailable", "Choose an available package or pull to refresh.")
        }
      case .unavailable:
        Notices.show("No packages available", "The store returned no packages for this app. Pull to refresh.")
      case .failed:
        Notices.show("Store unavailable", "Check your connection, then pull to refresh prices.")
      case .timedOut:
        Notices.show("The store took too long to respond", "Pull to refresh prices.")
      case .loading, .idle: break
      }
    }
  }

  private var balanceCard: some View {
    Image("walletArt")
      .resizable()
      .aspectRatio(364.0 / 109.0, contentMode: .fit)
      .accessibilityHidden(true)
      .overlay(alignment: .leading) {
        VStack(alignment: .leading, spacing: 6) {
          Text("My Diamonds").font(.headline)
          Text(catalog.wallet?.balance.formatted() ?? "—")
            .font(.system(.largeTitle, design: .rounded, weight: .black))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .accessibilityIdentifier("wallet.balance")
        }
        .padding(.leading, 29)
        .padding(.trailing, 118)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("wallet.balanceCard")
      }
  }

  private func offerRow(_ tier: RechargeTier) -> some View {
    let product = catalog.products[tier.productID]
    let price = product.flatMap(catalog.price)
    let reference = tier.price.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    let isSelected = selected == tier.slot && price != nil
    return Button { selected = tier.slot } label: {
      HStack(spacing: 12) {
        Image("diamond").resizable().scaledToFit().frame(width: 52, height: 52)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 5) {
          Text(tier.diamonds.formatted()).font(.title2.weight(.semibold))
          Text(price ?? "US price \(reference)")
            .font(.subheadline)
            .foregroundStyle(Color(red: 0.02, green: 0.42, blue: 0.56))
        }
        .layoutPriority(1)
        Spacer(minLength: 0)
        Image("walletGet")
          .resizable().scaledToFit().frame(width: 82, height: 39)
          .opacity(price == nil ? 0.4 : 1)
          .accessibilityHidden(true)
      }
      .padding(.leading, 18)
      .padding(.trailing, 9)
      .frame(minHeight: rowHeight)
      .background {
        Image("walletOffer")
          .resizable(capInsets: EdgeInsets(top: 21, leading: 21, bottom: 21, trailing: 21))
          .accessibilityHidden(true)
      }
      .overlay {
        if isSelected {
          RoundedRectangle(cornerRadius: 20).strokeBorder(Color(red: 0.15, green: 0.50, blue: 0.77), lineWidth: 2)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(price == nil || catalog.checkoutBusy)
    .accessibilityLabel("\(tier.diamonds.formatted()) Diamonds")
    .accessibilityValue(price ?? "Unavailable")
    .accessibilityAddTraits(isSelected ? .isSelected : [])
    .accessibilityIdentifier("wallet.package.\(tier.diamonds)")
  }

  private var activitySheet: some View {
    NavigationStack {
      List {
        if let items = catalog.wallet?.activity, !items.isEmpty {
          ForEach(items) { entry in
            HStack {
              VStack(alignment: .leading) {
                Text(entry.delta > 0 ? "Diamonds added" : "Diamonds spent")
                if let date = entry.date {
                  Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption)
                }
              }
              Spacer()
              Text(entry.delta.formatted(.number.sign(strategy: .always())))
                .font(.body.monospacedDigit().bold())
            }
          }
        } else { Text("No wallet activity yet") }
      }
      .navigationTitle("Recent activity")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { showingActivity = false } }
      }
    }
  }

  private func reload() async {
    catalog.retry(userInitiated: true)
    catalog.refreshProducts()
    do { try await catalog.loadWallet() }
    catch { Notices.error(error) }
  }
}
