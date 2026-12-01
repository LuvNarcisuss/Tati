import SwiftUI

struct PlannerScreen: View {
  let place: String
  @EnvironmentObject var store: TravelStore
  @State private var question = ""
  @State private var answer = ""
  @State private var sent = ""
  @State private var busy = false
  private let prompts = [
    "How can I find quiet places to explore?", "What should I pack for a weekend trip?",
    "Plan a walk with time for travel photos.",
  ]
  var body: some View {
    VStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          HStack {
            VStack(alignment: .leading) {
              Text("Trip Planner").font(.largeTitle.bold())
              Text("Where would you like to go?")
            }
            Spacer()
            Icon("planner", 88)
          }
          if answer.isEmpty {
            ForEach(prompts, id: \.self) { p in
              Button {
                question = p
              } label: {
                Text(p).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(
                  Palette.sand.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
              }
            }
          } else {
            Text(sent).foregroundStyle(.white).padding().background(
              .black, in: RoundedRectangle(cornerRadius: 14))
            Text(answer).travelField().textSelection(.enabled)
            Button("Save itinerary") {
              store.requireAccount {
                guard let id = store.me else { return }
                store.perform("savePlan") {
                  try await store.api.insert(
                    "plans", ["owner": id.key, "title": String(sent.prefix(100)), "body": answer])
                  Notices.show("Itinerary saved")
                }
              }
            }
          }
        }.padding()
      }
      HStack {
        TextField("Ask about your trip", text: $question, axis: .vertical).lineLimit(1...4)
          .travelField()
        IconButton(art: "send", label: "Send question") { ask() }.disabled(busy)
      }.padding()
    }.onAppear {
      if question.isEmpty && !place.isEmpty { question = "Plan a two-day trip to " + place + "." }
    }.navigationTitle("Travel Planner")
  }
  private func ask() {
    store.requireAccount {
      guard !question.clean.isEmpty, question.count <= 3000 else {
        Notices.show("Check your question", "Enter a travel question of up to 3,000 characters.")
        return
      }
      let approvedQuestion = question.clean
      Notices.show(
        "Send this question to Groq?",
        "Only the text below will be shared to generate an itinerary. Remove personal details before sending.\n\n"
          + approvedQuestion,
        choices: [
          .init(title: "Cancel", style: .cancel),
          .init(title: "Send question") { send(approvedQuestion) },
        ])
    }
  }
  private func send(_ text: String) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      do {
        struct Response: Decodable { let text: String }
        let data = try await store.api.request(
          "functions/v1/trip-planner", "POST",
          json: ["question": text, "consent": "share-this-question-with-groq"])
        let output = try JSONDecoder().decode(Response.self, from: data)
        sent = text
        answer = output.text
        question = ""
      } catch { Notices.error(error) }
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
let giftNames = ["Heart", "Crown", "Music", "Guitar", "Chest", "Car", "Unicorn", "Cake"]
struct GiftsScreen: View {
  let work: UUID
  @EnvironmentObject var store: TravelStore
  @State private var selected = "Heart"
  @State private var amount = 1
  @State private var balance = 0
  @State private var items: [OwnedGift] = []
  @State private var receipt = UUID()
  private var held: Int { items.first { $0.gift == selected }?.quantity ?? 0 }
  private var unit: Int { giftNames.prefix(4).contains(selected) ? 50 : 100 }
  private var cost: Int { max(0, amount - held) * unit }
  func load() async throws {
    balance = try await store.api.diamondWallet(in: .production).balance
    items = try await store.api.list("inventory")
  }
  var body: some View {
    VStack(spacing: 18) {
      LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
        ForEach(giftNames, id: \.self) { name in
          Button {
            selected = name
            receipt = UUID()
          } label: {
            VStack {
              Icon("gift" + name, 54)
              Text(name).font(.caption)
              HStack(spacing: 3) {
                Icon("diamond", 14)
                Text(giftNames.prefix(4).contains(name) ? "50" : "100")
              }.font(.caption2)
            }.padding(5).background(
              selected == name ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 13))
          }
        }
      }
      Stepper("Quantity   \(amount)", value: $amount, in: 1...99).onChange(of: amount) { _, _ in
        receipt = UUID()
      }
      Text("Balance  \(balance) Diamonds").frame(maxWidth: .infinity, alignment: .leading)
      MainButton(title: "Send Gift") {
        if cost > balance {
          Notices.show(
            "Insufficient Diamonds", "Recharge your wallet to send this gift.",
            choices: [
              .init(title: "Cancel", style: .cancel),
              .init(title: "Recharge") { store.go(.wallet) },
            ])
          return
        }
        Notices.show(
          "Send \(amount) × \(selected)?",
          "Use \(min(held,amount)) from your backpack and spend \(cost) Diamonds.",
          choices: [
            .init(title: "Cancel", style: .cancel),
            .init(title: "Send") {
              store.perform("gift") {
                _ = try await store.api.request(
                  "rest/v1/rpc/send_travel_gift", "POST",
                  json: [
                    "work": work.key, "item": selected, "amount": amount, "operation": receipt.key,
                  ])
                receipt = UUID()
                try await load()
                Notices.show("Gift sent")
              }
            },
          ])
      }
      Spacer()
    }.padding().navigationTitle("Send a Gift").task {
      do { try await load() } catch { Notices.error(error) }
    }
  }
}
struct BackpackScreen: View {
  @EnvironmentObject var store: TravelStore
  @State private var items: [OwnedGift] = []
  var body: some View {
    ScrollView {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
        ForEach(giftNames, id: \.self) { name in
          VStack {
            Icon("gift" + name, 57)
            Text(name)
            Text("× \(items.first{$0.gift==name}?.quantity ?? 0)").font(.caption)
          }.frame(maxWidth: .infinity).padding().background(
            .white.opacity(0.65), in: RoundedRectangle(cornerRadius: 16))
        }
      }.padding()
    }.navigationTitle("Backpack").task {
      do { items = try await store.api.list("inventory") } catch { Notices.error(error) }
    }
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
