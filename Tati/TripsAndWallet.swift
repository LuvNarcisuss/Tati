import CryptoKit
import SwiftUI

private struct PlanOption: Decodable, Identifiable, Equatable {
  let id: UUID
  let title: String
  let body: String
}
private struct PlannerTurn: Decodable, Identifiable, Equatable {
  let id: UUID
  let question: String
  let answers: [PlanOption]
}
private struct PlannerPrice: Decodable, Identifiable {
  let options: Int
  let diamonds: Int
  var id: Int { options }
}

struct PlannerScreen: View {
  let place: String
  @EnvironmentObject private var store: TravelStore
  @FocusState private var editing: Bool
  @State private var question = ""
  @State private var turns: [PlannerTurn] = []
  @State private var prices: [PlannerPrice] = []
  @State private var count = 1
  @State private var saved = Set<UUID>()
  @State private var sending = false
  @State private var loading = true
  private let prompts = ["How can I find quiet places to explore?", "What should I pack for a weekend trip?",
                         "Plan a walk with time for travel photos."]
  private var price: PlannerPrice? { prices.first { $0.options == count } }

  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 18) {
          if turns.isEmpty {
            HStack {
              Text("Trip Planner").font(.largeTitle.bold())
              Spacer()
              Icon("planner", 72)
            }
            ForEach(prompts, id: \.self) { prompt in
              Button { question = prompt } label: {
                Text(prompt).frame(maxWidth: .infinity, alignment: .leading).travelField()
              }
            }
          }
          ForEach(turns.reversed()) { turn in
            VStack(alignment: .leading, spacing: 10) {
              Text(turn.question).font(.headline)
              ForEach(turn.answers) { option in
                VStack(alignment: .leading, spacing: 6) {
                  Text(option.title).bold()
                  Text(option.body).textSelection(.enabled)
                  Button(saved.contains(option.id) ? "Saved" : "Save itinerary") { save(option) }
                    .disabled(saved.contains(option.id) || store.busy.contains(option.id.key))
                }.frame(maxWidth: .infinity, alignment: .leading).travelField()
              }
            }.id(turn.id)
          }
        }.padding()
      }.scrollDismissesKeyboard(.interactively)
        .refreshable { await reload() }

      VStack(alignment: .leading, spacing: 8) {
        if sending { Text("Generating plans…").font(.footnote).accessibilityAddTraits(.updatesFrequently) }
        if !prices.isEmpty {
          Picker("Number of alternative plans", selection: $count) {
            ForEach(prices) { tier in
              Text("\(tier.options) \(tier.options == 1 ? "plan" : "plans") · \(tier.diamonds) ♦").tag(tier.options)
                .accessibilityLabel("\(tier.options) plans for \(tier.diamonds) Diamonds")
            }
          }.pickerStyle(.segmented)
        } else if !loading {
          Button("Reload planner") { Task { await reload() } }
        }
        HStack {
          TextField("Ask about your trip", text: $question, axis: .vertical)
            .lineLimit(1...4).focused($editing).travelField()
          IconButton(art: "send", label: "Send question") { ask() }
            .disabled(price == nil || question.clean.isEmpty || loading)
        }
      }.disabled(sending).padding()
    }.navigationTitle("Travel Planner")
      .task {
        if question.isEmpty && !place.isEmpty { question = "Plan a two-day trip to " + place + "." }
        await reload()
      }
  }

  private func reload() async {
    guard let owner = store.me, !sending else { return }
    loading = true
    defer { loading = false }
    do {
      async let catalog: [PlannerPrice] = store.api.list("planner_prices", query: ["order": "options"])
      async let history: [PlannerTurn] = store.api.pages("rpc/planner_history", order: "created_at,id")
      struct SavedID: Decodable { let id: UUID }
      async let ids: [SavedID] = store.api.pages("plans", order: "id", filters: ["select": "id"])
      let (tiers, results, favorites) = try await (catalog, history, ids)
      guard store.me == owner, !sending else { return }
      prices = tiers
      turns = results
      saved = Set(favorites.map(\.id))
    } catch { Notices.error(error) }
  }

  private func ask() {
    guard let price, !sending, !loading else { return }
    let text = question.clean
    guard !text.isEmpty, text.count <= 3000 else {
      Notices.show("Check your question", "Enter a travel question of up to 3,000 characters.")
      return
    }
    let quantity = price.options == 1 ? "1 complete plan" : "\(price.options) complete alternatives"
    editing = false
    Notices.show("Generate \(quantity)?",
      "\(price.diamonds) Diamonds will be charged when all plans are ready. Only this question is shared with Groq. Remove personal details before sending.\n\n" + text,
      choices: [.init(title: "Cancel", style: .cancel), .init(title: "Generate for \(price.diamonds) Diamonds") {
        send(text, price: price)
      }])
  }

  private func send(_ text: String, price: PlannerPrice) {
    guard let owner = store.me, !sending else { return }
    let key = "Tati.planner.pending." + owner.key
    let fingerprint = SHA256.hash(data: Data("\(price.options)/\(price.diamonds)/\(text)".utf8))
      .map { String(format: "%02x", $0) }.joined()
    let previous = UserDefaults.standard.dictionary(forKey: key) as? [String: String]
    let id = previous?["fingerprint"] == fingerprint
      ? UUID(uuidString: previous?["id"] ?? "") ?? UUID() : UUID()
    UserDefaults.standard.set(["fingerprint": fingerprint, "id": id.key], forKey: key)
    sending = true
    editing = false
    Task {
      defer { sending = false }
      do {
        struct Result: Decodable { let answers: [PlanOption] }
        let data = try await store.api.request("functions/v1/trip-planner", "POST",
          json: ["request_id": id.key, "question": text, "options": price.options, "diamonds": price.diamonds,
                 "price_consent": true, "consent": "share-this-question-with-groq"])
        let result = try JSONDecoder().decode(Result.self, from: data)
        guard store.me == owner else { return }
        if !turns.contains(where: { $0.id == id }) {
          turns.append(PlannerTurn(id: id, question: text, answers: result.answers))
        }
        if (UserDefaults.standard.dictionary(forKey: key)?["id"] as? String) == id.key {
          UserDefaults.standard.removeObject(forKey: key)
        }
        question = ""
        do { try await PurchaseCatalog.shared.loadWallet() }
        catch {
          if store.me == owner { Notices.show("Plans ready", "Open your wallet to refresh your Diamond balance.") }
        }
      } catch { if store.me == owner { Notices.error(error) } }
    }
  }

  private func save(_ option: PlanOption) {
    guard let owner = store.me, !saved.contains(option.id) else { return }
    store.perform(option.id.key) {
      try await store.api.insert("plans",
        ["id": option.id.key, "owner": owner.key, "title": option.title, "body": option.body],
        ignoreDuplicate: true)
      guard store.me == owner else { return }
      saved.insert(option.id)
      Notices.show("Itinerary saved")
    }
  }
}

struct SavedPlans: View {
  @EnvironmentObject var store: TravelStore
  @State private var plans: [Plan] = []
  private func load() async throws {
    plans = try await store.api.list("plans", query: ["order": "created_at.desc"])
  }
  var body: some View {
    ScrollView {
      VStack(spacing: 12) {
        if plans.isEmpty { EmptyPanel(text: "No saved itineraries") }
        ForEach(plans) { p in
          DisclosureGroup(p.title) {
            Text(p.body).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            Button("Remove", role: .destructive) {
              store.perform("removePlan") {
                try await store.api.remove("plans", ["id": "eq." + p.id.key])
                try await load()
              }
            }
          }.travelField()
        }
      }.padding()
    }.navigationTitle("My Plans").task { do { try await load() } catch { Notices.error(error) } }
  }
}
struct CheckInScreen: View {
  @EnvironmentObject var store: TravelStore
  @State private var days: [String] = []
  private var week: [String] {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = Date()
    let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
    return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }.map {
      String($0.ISO8601Format().prefix(10))
    }
  }
  private var today: String { String(Date().ISO8601Format().prefix(10)) }
  private func load() async throws {
    let list: [Stamp] = try await store.api.list(
      "checkins", query: ["day": "gte." + (week.first ?? today)])
    days = list.map(\.day)
  }
  var body: some View {
    VStack(spacing: 15) {
      ZStack {
        Image("checkCalendar").resizable().scaledToFit()
        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10) {
          ForEach(Array(week.enumerated()), id: \.offset) { index, day in
            VStack {
              Text("Day \(index+1)").font(.caption.bold())
              Image(systemName: days.contains(day) ? "checkmark.seal.fill" : "circle")
              Text(String(day.suffix(5))).font(.caption2)
            }.frame(maxWidth: .infinity, minHeight: 60).background(
              day == today ? Palette.sand : Color.white.opacity(0.75),
              in: RoundedRectangle(cornerRadius: 10))
          }
        }.padding(.horizontal, 18).padding(.top, 65)
      }
      MainButton(title: days.contains(today) ? "Checked in today" : "Check in") {
        guard let id = store.me, !days.contains(today) else { return }
        store.perform("stamp") {
          try await store.api.insert("checkins", ["owner": id.key], ignoreDuplicate: true)
          try await load()
        }
      }.disabled(days.contains(today))
      Spacer()
    }.padding().navigationTitle("Daily Check-in").task {
      do { try await load() } catch { Notices.error(error) }
    }
  }
}
