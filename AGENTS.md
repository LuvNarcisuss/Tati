# Tati project rules

Tati is a native SwiftUI travel community for iPhone. Home, Clips, Inbox and Profile are its four roots. Use the supplied travel artwork and the dance reference's four-tab hierarchy. Public video features display recorded works. Community access requires a signed-in account. Account entry uses email, password and explicit consent. For an unregistered email, offer registration, then show an editable prefilled password and a blank confirmation field in a native alert. Successful registration signs the user in and opens the community. Route every user-facing error through the shared native alert presenter, including errors from sheets and players.

Use the dedicated Tati Supabase project. Keep public catalog data, private account data and uploaded media subject to their access policies. Never embed privileged credentials. Use the seven owner-supplied consumable tiers in `Tati/Resources/RechargeTiers.json`. Keep their identifiers and Diamond amounts aligned with the server catalog and the optional Xcode catalog. Display the localized price returned by StoreKit 1 at checkout.

Private messages, chat attachments, direct post shares and private calls require both travelers to follow each other. Enforce this on the server. After an unfollow, retain access to existing conversations under the usual privacy rules and end pending or active calls between the two travelers.

Publish curated interactions under official Tati topic accounts and keep the editorial attribution visible. Use a varied mix of one-way and mutual follows between topic accounts. Verify the actual follow rows, likes, comments and replies when releasing an editorial collection. Ordinary members choose their own follows and interactions.

Each account has one server-side Diamond wallet for recharge, transaction history and AI trip planning. AI trip planning costs 10 Diamonds for one complete plan, 25 for three alternatives and 35 for five. Require price and AI consent per generation. Persist the complete set and debit once. Keep paid history and saved plans private. Video gifting is retired.

The planning PDF predates the email/password decision and the current Diamond catalog. The latest user instructions and this file supersede its older sign-in and pricing suggestions. All project materials and application copy are English. Static inspection is permitted. Builds, type checks, simulator launches and runtime tests require explicit authorization. Resolve the named Tati QA iPhone for any authorized simulator work.
