import SwiftUI

struct HomeScreen: View {
  @EnvironmentObject var store: TravelStore
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        HStack {
          Text("Tati").font(.system(size: 38, weight: .black, design: .rounded))
          Spacer()
          IconButton(art: "create", label: "Create a post") {
            store.requireAccount { store.go(.create(false)) }
          }
          IconButton(art: "search", label: "Search") { store.go(.search) }
        }
        Button {
          store.go(.challenge)
        } label: {
          ZStack(alignment: .bottomLeading) {
            MediaPicture(asset: store.challenge?.cover_asset ?? "seine-summer-style")
            LinearGradient(
              colors: [.clear, .black.opacity(0.77)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
              Text("Weekly Challenge").font(.caption.bold())
              HStack {
                Text(store.challenge?.title ?? "Travel Challenge").font(.title2.bold())
                Spacer()
                Image(systemName: "arrow.up.right.circle.fill").font(.title2)
              }
            }.foregroundStyle(.white).padding(16)
          }.frame(height: 215).clipShape(RoundedRectangle(cornerRadius: 22))
        }.buttonStyle(.plain)
        Button {
          store.go(.planner(""))
        } label: {
          HStack {
            Icon("planner", 53)
            Text("Trip Planner").font(.headline)
            Spacer()
            Image(systemName: "arrow.up.right")
          }.padding(9).padding(.horizontal, 6).background(
            .white.opacity(0.88), in: RoundedRectangle(cornerRadius: 17))
        }.buttonStyle(.plain)
        if !store.travelers.filter({ $0.id != store.me }).isEmpty {
          Heading(text: "Travelers to Follow")
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
              ForEach(store.travelers.filter { $0.id != store.me }.prefix(12)) { person in
                VStack {
                  Button {
                    store.go(.traveler(person.id))
                  } label: {
                    Avatar(person: person, size: 56)
                  }
                  Text(person.name).font(.caption).lineLimit(1)
                  Button(store.follows(person.id) ? "Following" : "Follow") {
                    store.follow(person.id)
                  }.font(.caption2.bold())
                }.frame(width: 82)
              }
            }
          }
        } else {
          Heading(text: "Destinations")
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
              ForEach(places, id: \.self) { place in
                Button {
                  store.go(.place(place))
                } label: {
                  HStack(spacing: 8) {
                    if let work = store.published.first(where: { $0.place == place }) {
                      MediaPicture(asset: work.asset, file: work.poster).frame(
                        width: 37, height: 37
                      ).clipShape(Circle())
                    }
                    Text(place).font(.subheadline.bold())
                  }.padding(6).padding(.trailing, 7).background(.white.opacity(0.85), in: Capsule())
                }
              }
            }
          }
        }
        Heading(text: "Travel Tips")
        ForEach(store.published) { work in
          Button {
            store.open(work)
          } label: {
            VStack(alignment: .leading, spacing: 8) {
              WorkCover(work: work).aspectRatio(1.8, contentMode: .fit)
              Text(work.title).font(.headline).padding(.horizontal, 12)
              HStack {
                Text(store.byline(work))
                Spacer()
                Image(systemName: "heart")
                Text("\(store.counts[work.id]?.likes ?? 0)")
                Image(systemName: "bookmark")
              }.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(
                .bottom, 11)
            }.background(.white, in: RoundedRectangle(cornerRadius: 17)).clipShape(
              RoundedRectangle(cornerRadius: 17))
          }.buttonStyle(.plain)
        }
        if store.published.isEmpty { EmptyPanel(text: "No travel stories yet") }
      }.padding(.horizontal, 16).padding(.bottom, 15)
    }.refreshable { await store.reload() }
  }
  private var places: [String] {
    Array(Set(store.published.map(\.place).filter { !$0.isEmpty })).sorted()
  }
}
struct Avatar: View {
  let person: Traveler?
  var size: CGFloat = 45
  var body: some View {
    ZStack {
      if let file = person?.avatar {
        MediaPicture(file: file)
      } else {
        Palette.accent
        Text(String((person?.name ?? "T").prefix(1))).font(
          .system(size: size * 0.44, weight: .bold, design: .rounded))
      }
    }.frame(width: size, height: size).clipShape(Circle()).overlay(
      Circle().stroke(.white, lineWidth: 2))
  }
}
struct WorkCover: View {
  let work: Work
  var body: some View {
    ZStack {
      MediaPicture(asset: work.asset, file: work.poster ?? (work.isClip ? nil : work.files.first))
      if work.isClip { Icon("play", 36) }
    }.clipped()
  }
}
struct WorkGrid: View {
  let works: [Work]
  @EnvironmentObject var store: TravelStore
  var body: some View {
    if works.isEmpty {
      EmptyPanel(text: "No posts yet")
    } else {
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 12) {
        ForEach(works) { work in
          Button {
            store.open(work)
          } label: {
            VStack(alignment: .leading, spacing: 0) {
              ZStack(alignment: .bottomTrailing) {
                WorkCover(work: work)
                if work.isClip {
                  Text(work.length).font(.caption2.bold()).foregroundStyle(.white).padding(4)
                    .background(.black.opacity(0.55), in: Capsule()).padding(6)
                }
              }.aspectRatio(0.83, contentMode: .fit)
              VStack(alignment: .leading, spacing: 3) {
                Text(work.title).font(.subheadline.bold()).lineLimit(2)
                if !work.place.isEmpty {
                  Text(work.place).font(.caption).foregroundStyle(.white.opacity(0.75))
                }
              }.padding(9).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white)
            }.background(.black).clipShape(RoundedRectangle(cornerRadius: 15))
          }.buttonStyle(.plain)
        }
      }
    }
  }
}
struct ClipsScreen: View {
  @EnvironmentObject var store: TravelStore
  @State private var popular = false
  private var clips: [Work] {
    let result = store.published.filter(\.isClip)
    return popular
      ? result.sorted { (store.counts[$0.id]?.likes ?? 0) > (store.counts[$1.id]?.likes ?? 0) }
      : result
  }
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text("Travel Clips").font(.largeTitle.bold())
          Spacer()
          IconButton(art: "search", label: "Search") { store.go(.search) }
        }
        Picker("Explore clips", selection: $popular) {
          Text("All").tag(false)
          Text("Popular").tag(true)
        }.pickerStyle(.segmented)
        WorkGrid(works: clips)
      }.padding(16)
    }.refreshable { await store.reload() }
  }
}
struct WorkCollection: View {
  let title: String, works: [Work]
  var body: some View { ScrollView { WorkGrid(works: works).padding(14) }.navigationTitle(title) }
}
struct SearchScreen: View {
  @EnvironmentObject var store: TravelStore
  @State private var term = ""
  @FocusState private var focus: Bool
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 13) {
        TextField("Places, travelers or stories", text: $term).travelField().focused($focus)
          .submitLabel(.search).onSubmit { focus = false }
        if !term.clean.isEmpty {
          let match = store.published.filter {
            [$0.title, $0.place, store.byline($0)].joined(separator: " ")
              .localizedCaseInsensitiveContains(term.clean)
          }
          ForEach(store.travelers.filter { $0.name.localizedCaseInsensitiveContains(term.clean) }) {
            person in
            Button {
              store.go(.traveler(person.id))
            } label: {
              HStack {
                Avatar(person: person)
                Text(person.name)
                Spacer()
              }.travelField()
            }
          }
          WorkGrid(works: match)
        }
      }.padding()
    }.navigationTitle("Search").onAppear { focus = true }
  }
}
struct ChallengeScreen: View {
  @EnvironmentObject var store: TravelStore
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        MediaPicture(asset: store.challenge?.cover_asset ?? "seine-summer-style").frame(height: 235)
          .clipShape(RoundedRectangle(cornerRadius: 20))
        Heading(text: store.challenge?.title ?? "Weekly Challenge")
        Text(store.challenge?.brief ?? "")
        if let end = store.challenge?.closing {
          Text("Closes " + end.formatted(date: .abbreviated, time: .omitted)).font(.caption)
        }
        MainButton(title: store.challenge?.open == true ? "Join Challenge" : "Challenge closed") {
          store.requireAccount {
            Notices.show(
              "Join this challenge?", "Add your travel post to this challenge.",
              choices: [
                .init(title: "Cancel", style: .cancel),
                .init(title: "Join") { store.go(.create(true)) },
              ])
          }
        }
        .disabled(store.challenge?.open != true)
        Heading(text: "Entries")
        WorkGrid(
          works: store.published.filter { $0.challenge && $0.challenge_id == store.challenge?.id })
      }.padding()
    }.navigationTitle("Weekly Challenge")
  }
}
struct PlaceScreen: View {
  let place: String
  @EnvironmentObject var store: TravelStore
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Heading(text: place)
        MainButton(title: "Plan a Trip") { store.go(.planner(place)) }
        WorkGrid(works: store.published.filter { $0.place == place })
      }.padding()
    }.navigationTitle("Destination")
  }
}
