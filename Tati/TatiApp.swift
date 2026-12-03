import PDFKit
import SwiftUI

@main
struct TatiApp: App {
  @StateObject private var store = TravelStore()
  @Environment(\.scenePhase) private var scenePhase

  private var visibleRelationships: UUID? {
    guard scenePhase == .active, !store.entry else { return nil }
    switch store.path.last {
    case .traveler(let id), .connections(let id, _): return id
    case .chat, .sharePost: return store.me
    case nil where store.tab == 3: return store.me
    default: return nil
    }
  }

  var body: some Scene {
    WindowGroup {
      Group {
        if store.entry {
          EntryScreen()
        } else {
          NavigationStack(path: $store.path) {
            ZStack {
              Paper()
              Group {
                switch store.tab {
                case 0: HomeScreen()
                case 1: ClipsScreen()
                case 2: InboxScreen()
                default: ProfileScreen(author: store.me.map(WorkAuthor.traveler), personal: true)
                }
              }
            }
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom, spacing: 0) { Dock() }
            .navigationDestination(for: Screen.self) { destination in
              ZStack {
                Paper()
                RouteScreen(route: destination)
              }
              .navigationBarTitleDisplayMode(.inline)
              .toolbarBackground(.hidden, for: .navigationBar)
            }
          }
          .fullScreenCover(item: $store.currentCall) { route in
            PrivateCallScreen(route: route).interactiveDismissDisabled()
          }
          .sheet(isPresented: $store.showAuth) { AccountForm(isGate: true) }
        }
      }
      .environmentObject(store)
      .task(id: visibleRelationships) {
        guard let person = visibleRelationships else { return }
        while !Task.isCancelled {
          try? await store.refreshRelationships(for: person)
          do { try await Task.sleep(for: .seconds(15)) } catch { return }
        }
      }
      .onOpenURL { store.accept($0) }
      .onAppear { PurchaseCatalog.shared.attach(store) }
      .onChange(of: store.me) { _, _ in PurchaseCatalog.shared.retry() }
      .tint(.black)
      .preferredColorScheme(.light)
    }
  }
}
struct RouteScreen: View {
  let route: Screen
  @EnvironmentObject private var store: TravelStore
  @ViewBuilder var body: some View {
    switch route {
    case .search: SearchScreen()
    case .create(let challenge): Composer(challenge: challenge)
    case .challenge: ChallengeScreen()
    case .player(let id): ClipPlayerScreen(first: id)
    case .journal(let id): JournalScreen(workID: id)
    case .traveler(let id): ProfileScreen(author: .traveler(id))
    case .contributor(let name): ProfileScreen(author: .contributor(name))
    case .place(let place): PlaceScreen(place: place)
    case .reports: ReportedScreen()
    case .planner(let place): PlannerScreen(place: place)
    case .plans: SavedPlans()
    case .saved:
      WorkCollection(
        title: "Saved", works: store.published.filter { store.reacting($0.id, "save") })
    case .drafts: DraftList()
    case .edit: EditProfileScreen()
    case .settings: SettingsScreen()
    case .wallet: WalletScreen()
    case .checkin: CheckInScreen()
    case .blocked: BlockedScreen()
    case .connections(let id, let following): ConnectionsScreen(person: id, following: following)
    case .chat(let id): ChatScreen(peer: id)
    case .activity(let kind): ActivityScreen(kind: kind)
    case .sharePost(let id): SharePostScreen(id: id)
    case .agreement(let name): AgreementScreen(name: name)
    }
  }
}
enum Palette {
  static let sky = Color(red: 0.66, green: 0.91, blue: 0.99)
  static let sand = Color(red: 1, green: 0.86, blue: 0.60)
  static let accent = LinearGradient(
    colors: [sky, Color.white, sand], startPoint: .leading, endPoint: .trailing)
}
struct Paper: View {
  var body: some View { Image("scene").resizable().ignoresSafeArea().accessibilityHidden(true) }
}
struct Icon: View {
  var name: String
  var size: CGFloat = 28
  init(_ name: String, _ size: CGFloat = 28) {
    self.name = name
    self.size = size
  }
  var body: some View {
    Image(name).resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
  }
}
struct IconButton: View {
  let art: String, label: String
  var size: CGFloat = 30
  let action: () -> Void
  var body: some View {
    Button(action: action) { Icon(art, size).frame(minWidth: 44, minHeight: 44) }.buttonStyle(
      .plain
    ).accessibilityLabel(label)
  }
}
struct MainButton: View {
  var title: String
  var busy = false
  var action: () -> Void
  var body: some View {
    Button(action: action) {
      Group { if busy { ProgressView().tint(.white) } else { Text(title).bold() } }
        .frame(maxWidth: .infinity, minHeight: 52).foregroundStyle(.white).background(
          .black, in: Capsule())
    }.disabled(busy)
  }
}
struct Heading: View {
  let text: String
  var body: some View {
    Text(text).font(.system(size: 24, weight: .black, design: .rounded)).frame(
      maxWidth: .infinity, alignment: .leading)
  }
}
struct EmptyPanel: View {
  let text: String
  var body: some View {
    VStack(spacing: 12) {
      Icon("empty", 64)
      Text(text).font(.subheadline).foregroundStyle(.secondary)
    }.padding(.vertical, 42).frame(maxWidth: .infinity)
  }
}
struct MediaPicture: View {
  var asset: String?
  var file: String?
  @EnvironmentObject private var store: TravelStore
  @State private var url: URL?
  var body: some View {
    GeometryReader { geo in
      Group {
        if let asset {
          Image(asset).resizable().scaledToFill()
        } else if let url {
          AsyncImage(url: url) { phase in
            switch phase {
            case .success(let image): image.resizable().scaledToFill()
            case .failure:
              Color.white.opacity(0.5).onAppear {
                Notices.show("Image unavailable", "Please try again later.")
              }
            default: ProgressView()
            }
          }
        } else {
          Palette.accent
        }
      }.frame(width: geo.size.width, height: geo.size.height).clipped()
    }.contentShape(Rectangle()).task(id: file) {
      url = nil
      if let file { do { url = try await store.media(file) } catch { Notices.error(error) } }
    }
  }
}
struct Dock: View {
  @EnvironmentObject var store: TravelStore

  var body: some View {
    HStack(spacing: 0) {
      tab(0, title: "Home", image: "navHome")
      tab(1, title: "Clips", image: "navClips")
      Button {
        store.go(.planner(""))
      } label: {
        Icon("create", 44)
          .frame(maxWidth: .infinity, minHeight: 53)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("AI Trip Planner")
      tab(2, title: "Inbox", image: "navInbox")
      tab(3, title: "Profile", image: "navProfile")
    }.padding(.top, 3).background(.black)
  }

  private func tab(_ index: Int, title: String, image: String) -> some View {
    let selected = store.tab == index
    return Button {
      store.select(index)
    } label: {
      VStack(spacing: 3) {
        Icon(image + (selected ? "On" : ""), 25)
        Text(title).font(.caption2)
      }
      .foregroundStyle(selected ? Color.white : Color.gray)
      .frame(maxWidth: .infinity, minHeight: 53)
      .contentShape(Rectangle())
    }.accessibilityAddTraits(selected ? .isSelected : [])
  }
}
struct EntryScreen: View {
  @EnvironmentObject private var store: TravelStore
  @State private var step = -1
  @AppStorage("Tati.onboarding.seen") private var seen = false
  var body: some View {
    if step == 3 {
      AccountForm(isGate: false, onBack: { step = -1 })
    } else if step == -1 {
      WelcomeScreen(
        returning: store.api.session != nil,
        enter: {
          if store.api.session != nil {
            store.perform("resume") { try await store.resumeSession() }
          } else {
            step = 3
          }
        },
        switchAccount: {
          do {
            try store.leave()
            step = 3
          } catch { Notices.error(error) }
        })
    } else {
      ZStack {
        Paper()
        VStack(spacing: 14) {
          HStack {
            Spacer()
            Button("Skip") {
              seen = true
              step = -1
            }
          }.padding(.horizontal)
          Text(["Start Your Journey", "Discover Travel Clips", "AI Trip Planner"][step]).font(
            .largeTitle.bold())
          Text(
            [
              "Discover the world with other travelers.", "Save a place that catches your eye.",
              "Shape a trip around the places you love.",
            ][step]
          ).font(.subheadline)
          MediaPicture(asset: ["journeyArt", "clipArt", "planArt"][step]).clipShape(
            RoundedRectangle(cornerRadius: 25)
          ).padding(.horizontal, 18)
          HStack {
            ForEach(0..<3) { i in
              Circle().fill(i == step ? .black : .gray.opacity(0.35)).frame(width: 7, height: 7)
            }
          }
          MainButton(title: step == 2 ? "Let's Go" : "Continue") {
            if step == 2 {
              seen = true
              step = -1
            } else {
              step += 1
            }
          }.padding(.horizontal, 20)
        }.padding(.vertical, 10)
      }
    }
  }
}
private struct WelcomeScreen: View {
  let returning: Bool
  let enter: () -> Void
  let switchAccount: () -> Void
  @State private var agreement: String?

  var body: some View {
    GeometryReader { area in
      let width = area.size.width
      let top = area.safeAreaInsets.top
      let height = area.size.height + top + area.safeAreaInsets.bottom
      let buttonHeight = max(48, min(width * 60 / 390, 68))
      let buttonCenter = height * 623 / 844 - top
      ZStack(alignment: .topLeading) {
        Color.clear
        Button(action: enter) {
          Text(returning ? "Continue" : "Log in")
            .font(.system(size: 23, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: width * 0.90, height: buttonHeight)
            .background(.black, in: Capsule())
        }
        .buttonStyle(.plain)
        .position(x: width / 2, y: buttonCenter)
        if returning {
          Button("Switch account", action: switchAccount)
            .position(x: width / 2, y: buttonCenter + buttonHeight / 2 + 24)
        }
        Text("By signing up, you agree to the [Terms of Use](tati-agreement:terms) & [Privacy Policy](tati-agreement:privacy)")
          .font(.caption)
          .foregroundStyle(.black.opacity(0.72))
          .tint(.black)
          .multilineTextAlignment(.center)
          .frame(width: min(226, width - 48), height: 64)
          .position(x: width / 2, y: min(height * 774 / 844 - top, area.size.height - 28))
          .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "tati-agreement" else { return .systemAction }
            agreement = url.absoluteString == "tati-agreement:terms" ? "Terms of Use" : "Privacy Policy"
            return .handled
          })
      }
    }
    .background {
      GeometryReader { canvas in
        Image("welcomeArt").resizable().scaledToFill()
          .frame(width: canvas.size.width, height: canvas.size.height).clipped()
          .accessibilityLabel("Welcome to Tati").accessibilityAddTraits(.isHeader)
      }.ignoresSafeArea()
    }
    .accountAgreement($agreement)
  }
}
private struct RegistrationField: UIViewRepresentable {
  let title: String
  @Binding var value: String

  func makeUIView(context: Context) -> UITextField {
    let field = UITextField()
    field.isSecureTextEntry = true
    field.textContentType = .newPassword
    field.clearsOnBeginEditing = false
    field.delegate = context.coordinator
    field.placeholder = title
    field.accessibilityLabel = title
    field.autocapitalizationType = .none
    field.autocorrectionType = .no
    field.font = .preferredFont(forTextStyle: .body)
    field.adjustsFontForContentSizeCategory = true
    field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
  }

  func updateUIView(_ field: UITextField, context: Context) {
    context.coordinator.value = $value
    if !field.isFirstResponder, field.text != value { field.text = value }
  }
  func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

  final class Coordinator: NSObject, UITextFieldDelegate {
    var value: Binding<String>
    init(value: Binding<String>) { self.value = value }
    @objc func changed(_ field: UITextField) { value.wrappedValue = field.text ?? "" }
    func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange, replacementString text: String) -> Bool {
      let current = (field.text ?? "") as NSString
      guard NSMaxRange(range) <= current.length else { return false }
      let next = current.replacingCharacters(in: range, with: text)
      field.text = next
      value.wrappedValue = next
      if let cursor = field.position(from: field.beginningOfDocument, offset: range.location + (text as NSString).length) {
        field.selectedTextRange = field.textRange(from: cursor, to: cursor)
      }
      return false
    }
  }
}

struct AccountForm: View {
  let isGate: Bool
  var onBack: (() -> Void)? = nil
  @EnvironmentObject var store: TravelStore
  @State private var register = false
  @State private var agreed = false
  @State private var busy = false
  @State private var email = ""
  @State private var password = ""
  @State private var confirmation = ""
  @State private var registrationEmail = ""
  @State private var registrationPassword = ""
  @State private var agreement: String?
  var body: some View {
    ZStack {
      Paper()
      ScrollView {
        VStack(spacing: 14) {
          if isGate || onBack != nil {
            HStack {
              if isGate {
                Spacer()
                IconButton(art: "close", label: "Close") { store.showAuth = false }
              } else if let onBack {
                IconButton(art: "walletBack", label: "Back", size: 24, action: onBack)
                Spacer()
              }
            }
          }
          Image("brandMark").resizable().frame(width: 100, height: 100)
            .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
            .accessibilityLabel("Tati")
          Text(register ? "Create your account" : "Log in").font(
            .system(size: 32, weight: .black, design: .rounded))
          TextField("Email address", text: $email).keyboardType(.emailAddress).textContentType(
            .username
          ).textInputAutocapitalization(.never).autocorrectionDisabled().travelField()
          if register {
            RegistrationField(title: "Password", value: $password).travelField()
            RegistrationField(title: "Confirm password", value: $confirmation).travelField()
          } else {
            SecureField("Password", text: $password).textContentType(.password).travelField()
          }
          HStack(alignment: .center, spacing: 8) {
            Button {
              agreed.toggle()
            } label: {
              Image(systemName: agreed ? "checkmark.square.fill" : "square").font(.title2)
            }.accessibilityLabel("Accept agreements").accessibilityValue(
              agreed ? "Selected" : "Not selected")
            ViewThatFits {
              HStack(spacing: 3) { agreementLinks }
              VStack(alignment: .leading, spacing: 4) { agreementLinks }
            }
          }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
          MainButton(title: register ? "Sign up" : "Sign in", busy: busy, action: submit)
          HStack(spacing: 4) {
            Text(register ? "Have an account?" : "Don’t have an account?")
            Button {
              register.toggle()
              password = ""
              confirmation = ""
            } label: {
              Text(register ? "Sign in" : "Sign up").underline().bold()
            }
          }.font(.subheadline)
        }.padding(22).disabled(busy)
      }.scrollDismissesKeyboard(.interactively)
    }.accountAgreement($agreement)
  }
  @ViewBuilder private var agreementLinks: some View {
    Text("I accept the")
    Button("Terms of Use") { agreement = "Terms of Use" }.underline()
    Text("and")
    Button("Privacy Policy") { agreement = "Privacy Policy" }.underline()
  }
  private func submit() {
    let address = email.clean.lowercased()
    guard address.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    else {
      Notices.show("Check your email", "Enter a valid email address.")
      return
    }
    guard !password.isEmpty else {
      Notices.show("Enter a password")
      return
    }
    guard !register || password.count >= 6 else {
      Notices.show("Use at least six characters")
      return
    }
    guard !register || password == confirmation else {
      Notices.show("Passwords do not match", "Enter the same password in both fields.")
      return
    }
    guard agreed else {
      Notices.show(
        "Agreement required", "Read and accept the Terms of Use and Privacy Policy to continue.")
      return
    }
    authenticate(address, password: password, creatingAccount: register)
  }

  private func showRegistrationPasswords() {
    confirmation = ""
    Notices.show("Confirm your password", secureFields: [
      ("Password", $registrationPassword), ("Confirm password", $confirmation)
    ], choices: [.init(title: "Confirm", run: confirmRegistration)])
  }

  private func confirmRegistration() {
    let retry = Notices.Choice(title: "OK", run: showRegistrationPasswords)
    guard registrationPassword.count >= 6 else {
      Notices.show("Use at least six characters", choices: [retry])
      return
    }
    guard !confirmation.isEmpty, registrationPassword == confirmation else {
      Notices.show("Passwords do not match", "Enter the same password in both fields.", choices: [retry])
      return
    }
    let chosenPassword = registrationPassword
    registrationPassword = ""
    confirmation = ""
    authenticate(registrationEmail, password: chosenPassword, creatingAccount: true)
  }

  private func authenticate(_ address: String, password enteredPassword: String, creatingAccount: Bool) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      var created = false
      do {
        if creatingAccount {
          try await store.api.register(address, enteredPassword)
          created = true
          register = false
          email = address
          password = enteredPassword
          confirmation = ""
        }
        try await store.signIn(email: address, password: enteredPassword)
        if created { Notices.show("Registration successful") }
      } catch SignInError.registrationAvailable where !creatingAccount {
        Notices.show("Sign up with this email?", address, choices: [
          .init(title: "OK") {
            registrationEmail = address
            registrationPassword = enteredPassword
            showRegistrationPasswords()
          }
        ])
      } catch {
        if created {
          Notices.show("Account created", "Sign in to finish opening Tati.")
        } else {
          Notices.error(error)
        }
      }
    }
  }
}
extension View {
  fileprivate func accountAgreement(_ name: Binding<String?>) -> some View {
    sheet(isPresented: Binding(get: { name.wrappedValue != nil }, set: { if !$0 { name.wrappedValue = nil } })) {
      NavigationStack {
        AgreementScreen(name: name.wrappedValue ?? "Privacy Policy").toolbar {
          Button("Done") { name.wrappedValue = nil }
        }
      }
    }
  }

  func travelField() -> some View {
    padding(14).frame(maxWidth: .infinity, alignment: .leading).background(
      .white.opacity(0.94), in: RoundedRectangle(cornerRadius: 14)
    ).overlay(RoundedRectangle(cornerRadius: 14).stroke(.black.opacity(0.18)))
  }
}
struct AgreementScreen: UIViewRepresentable {
  let name: String
  func makeUIView(context: Context) -> PDFView {
    let view = PDFView()
    view.autoScales = true
    view.displayMode = .singlePageContinuous
    return view
  }
  func updateUIView(_ view: PDFView, context: Context) {
    guard
      let url = Bundle.main.url(
        forResource: name == "Privacy Policy" ? "PrivacyPolicy" : "TermsOfUse", withExtension: "pdf"
      ), let doc = PDFDocument(url: url)
    else {
      DispatchQueue.main.async { Notices.show("Document unavailable") }
      return
    }
    if view.document?.documentURL != url { view.document = doc }
  }
}

struct MissingContent: View {
  let message: String
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    Color.clear.onAppear {
      Notices.show("Content unavailable", message, onDismiss: { dismiss() })
    }
  }
}
