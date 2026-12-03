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
            MediaPicture(asset: store.challengeCover)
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
            LazyHStack(spacing: 12) {
              ForEach(store.travelers.filter { $0.id != store.me }) { person in
                VStack {
                  Button {
                    store.go(.traveler(person.id))
                  } label: {
                    Avatar(person: person, size: 56)
                  }
                  Text(person.nickname).font(.caption).lineLimit(2)
                    .multilineTextAlignment(.center)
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
                    if let work = journals.first(where: { $0.place == place }) {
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
        ForEach(journals) { work in
          WorkCard(work: work, style: .featured, showsMenu: true)
        }
        if journals.isEmpty { EmptyPanel(text: "No travel stories yet") }
      }.padding(.horizontal, 16).padding(.bottom, 15)
    }.refreshable { await store.reload() }
  }
  private var journals: [Work] { store.published.filter { !$0.isClip } }
  private var places: [String] {
    Array(Set(journals.map(\.place).filter { !$0.isEmpty })).sorted()
  }
}
struct Avatar: View {
  let person: Traveler?
  var size: CGFloat = 45
  var body: some View {
    ZStack {
      if let person, person.usesUploadedAvatar, let file = person.avatar {
        MediaPicture(file: file)
      } else if let person, let asset = TravelerPresentation.avatarAsset(for: person) {
        MediaPicture(asset: asset)
      } else if let number = person?.portraitNumber {
        if number <= TravelerPresentation.landmarks.count {
          MediaPicture(asset: TravelerPresentation.landmarks[number - 1])
        } else {
          Color(hue: Double(number % 43) / 43, saturation: 0.65, brightness: 0.55)
          VStack(spacing: 0) {
            Image(systemName: "mountain.2.fill").font(.system(size: size * 0.26))
            Text(String(number, radix: 36).uppercased())
              .font(.system(size: size * 0.24, weight: .bold, design: .rounded))
              .lineLimit(1).minimumScaleFactor(0.4)
          }.foregroundStyle(.white).padding(.horizontal, size * 0.12)
        }
      } else {
        Palette.accent
        Text(String((person?.nickname ?? "T").prefix(1))).font(
          .system(size: size * 0.44, weight: .bold, design: .rounded))
      }
    }.frame(width: size, height: size).clipShape(Circle()).overlay(
      Circle().stroke(.white, lineWidth: 2))
      .contentShape(Circle())
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(person.map { "Profile photo of " + $0.nickname } ?? "Profile photo")
  }
}
struct WorkAuthorAvatar: View {
  let author: WorkAuthor
  let size: CGFloat
  @EnvironmentObject private var store: TravelStore

  var body: some View {
    switch author {
    case .traveler(let id):
      Avatar(person: store.travelers.first { $0.id == id }, size: size)
    case .contributor(let name):
      // The same credited artwork represents the contributor on every surface.
      let portrait = store.works.lazy.filter { $0.status == "published" && $0.author == author && $0.asset != nil }
        .min { $0.id.key < $1.id.key }?.asset
      ZStack {
        if let portrait {
          MediaPicture(asset: portrait)
        } else {
          Palette.accent
          Text(name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined())
            .font(.system(size: size * 0.36, weight: .bold)).foregroundStyle(.black)
        }
      }
      .frame(width: size, height: size).clipShape(Circle())
      .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
      .accessibilityElement(children: .ignore).accessibilityLabel("Profile photo of " + name)
    }
  }
}

struct WorkAuthorLink: View {
  let author: WorkAuthor
  let size: CGFloat
  var showsName = false
  @EnvironmentObject private var store: TravelStore

  var body: some View {
    let name = store.authorName(author)
    Button {
      if store.path.last != author.profile { store.go(author.profile) }
    } label: {
      HStack(spacing: 8) {
        WorkAuthorAvatar(author: author, size: size)
          .accessibilityHidden(true)
        if showsName { Text(name).font(.subheadline.weight(.semibold)) }
      }
      .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("View profile of " + name)
  }
}

private struct WorkCover: View {
  let work: Work
  var body: some View {
    ZStack {
      MediaPicture(asset: work.asset, file: work.poster ?? (work.isClip ? nil : work.files.first))
      if work.isClip { Icon("play", 36) }
    }.clipped()
  }
}

private struct WorkCard: View {
  enum Style { case featured, grid }

  let work: Work
  let style: Style
  let showsMenu: Bool
  @EnvironmentObject private var store: TravelStore

  private var coverRatio: CGFloat { style == .featured ? 1.8 : 0.83 }

  var body: some View {
    ZStack(alignment: .topLeading) {
      Button { store.open(work) } label: {
        VStack(alignment: .leading, spacing: 0) {
          Color.clear.aspectRatio(coverRatio, contentMode: .fit)
            .overlay { WorkCover(work: work) }.clipped()
            .overlay(alignment: .bottomTrailing) {
              if work.isClip {
                Text(work.length).font(.caption2.bold()).foregroundStyle(.white).padding(4)
                  .background(.black.opacity(0.55), in: Capsule()).padding(6)
              }
            }
          details
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel([work.title, work.place, work.isClip ? work.length : ""]
        .filter { !$0.isEmpty }.joined(separator: ", "))
      .accessibilityIdentifier("work.card." + work.id.key)

      if let author = work.author {
        Color.clear.aspectRatio(coverRatio, contentMode: .fit)
          .allowsHitTesting(false).accessibilityHidden(true)
          .overlay(alignment: .bottomLeading) {
            WorkAuthorLink(author: author, size: style == .featured ? 34 : 30)
              .accessibilityIdentifier("work.card.author." + work.id.key)
              .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
              .padding(4)
          }
      }
    }
    .overlay(alignment: .topTrailing) {
      if showsMenu {
        WorkOptionsMenu(work: work)
          .accessibilityLabel("More options for " + work.title)
          .accessibilityIdentifier("work.card.more." + work.id.key)
          .padding(6)
      }
    }
    .background(style == .featured ? Color.white : Color.black)
    .clipShape(RoundedRectangle(cornerRadius: style == .featured ? 17 : 15))
  }

  @ViewBuilder private var details: some View {
    if style == .featured {
      VStack(alignment: .leading, spacing: 8) {
        Text(work.title).font(.headline)
        HStack {
          Text(store.byline(work))
          Spacer()
          Image(systemName: "heart")
          Text("\(store.counts[work.id]?.likes ?? 0)")
          if let count = store.counts[work.id]?.editorial_likes, count > 0 {
            Text("(\(count) editorial)")
          }
          Image(systemName: "bookmark")
        }.font(.caption).foregroundStyle(.secondary)
      }
      .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 11)
    } else {
      VStack(alignment: .leading, spacing: 3) {
        Text(work.title).font(.subheadline.bold()).lineLimit(2)
        if !work.place.isEmpty {
          Text(work.place).font(.caption).foregroundStyle(.white.opacity(0.75))
        }
      }
      .padding(9).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(.white)
    }
  }
}

struct WorkGrid: View {
  let works: [Work]
  var showsCardMenus = false
  var body: some View {
    if works.isEmpty {
      EmptyPanel(text: "No posts yet")
    } else {
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 12) {
        ForEach(works) { work in
          WorkCard(work: work, style: .grid, showsMenu: showsCardMenus)
        }
      }
    }
  }
}
struct ClipsScreen: View {
  @EnvironmentObject var store: TravelStore
  @State private var popular = false
  private var clips: [Work] {
    let result = store.discoveryClips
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
        WorkGrid(works: clips, showsCardMenus: true)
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
          ForEach(store.travelers.filter { $0.nickname.localizedCaseInsensitiveContains(term.clean) }) {
            person in
            Button {
              store.go(.traveler(person.id))
            } label: {
              HStack {
                Avatar(person: person)
                Text(person.nickname)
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
        MediaPicture(asset: store.challengeCover).frame(height: 235)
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
