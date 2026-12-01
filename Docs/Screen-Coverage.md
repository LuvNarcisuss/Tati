# Screen coverage

The requested dance reference (33-36) supplies the four-root navigation and Home layout. The travel reference (37-45) supplies the sky-to-sand background, media grids, profile cards, balances, gifts, notices and planner artwork. Artwork.json records the source of each installed image family. This mapping compares the implementation to the boards at source level.

| Reference surface or state | Tati screen and behavior | Source |
| --- | --- | --- |
| Launch, icon, three introduction panels, login | The native launch screen and Home Screen icon use the supplied smile logo. The welcome screen uses the full gradient, planet and Welcome lettering from the login export. Log in opens the email form directly. The account form offers sign-in, registration and agreement reading. An unregistered email opens a registration prompt followed by two secure password fields. Registration signs the traveler in and opens the community. A valid session is required to enter the community. | LaunchScreen.storyboard, TatiApp.swift |
| Home, join challenge alert, tab states | Four travel roots. Weekly challenge with deadline and entries, travelers or destinations, travel tips, search and creation. | Discovery.swift |
| Live and Popular grids, travel video grid | All and Popular recorded clips with duration, place and playable cover. | Discovery.swift |
| Live room, visitor roster and author sheet | Recorded player, playback position, author profile, comments, saves, gifts and sharing. The online roster and live chat have been retired. | Playback.swift |
| Empty creation, room creation, media selected, post preview, submission acknowledgement | Camera or ordered photo picker, trim window for long videos, cover-frame selection, place and challenge, local drafts, review submission and post status. | Publishing.swift |
| Video detail and discussion | Native playback, comments, author links, reply mentions, comment reports and owner's delete action. Photo journals open an ordered sequence of photos. | Playback.swift |
| AI planner and onboarding robot | Question suggestions, destination entry, per-question consent, authenticated inference and private saved itineraries. | TripsAndWallet.swift |
| Inbox, likes, system notices and chat | Private text, photo and voice messages, unread counts, activity categories, read status, profile access and post sharing. | People.swift, ChatMedia.swift |
| Outgoing and connected private video | Foreground invitation, response, real connection state, local and remote video, speaker, mute, hang-up and timeout. | PrivateCall.swift |
| Own profile, visitor profile, edit profile, followers and following | Cover and avatar editing, public work grid, follow/unfollow, chat, personal collections, drafts and blocked users. | People.swift |
| Block/report action sheet, report reasons, blacklist | Contextual reporting and confirmed blocking, database-enforced visibility, restricted messaging and unblock action. | TravelStore.swift, People.swift |
| Gifts, spend confirmation, insufficient balance | Eight illustrated gifts, inventory use, quantity and cost confirmation, wallet recovery and atomic gift receipt. | TripsAndWallet.swift |
| Recharge, backpack and daily check-in | Seven owner-confirmed consumable packages, real inventory rows, verified balance and a seven-day stamp calendar. | WalletScreen.swift, PurchaseCatalog.swift, TripsAndWallet.swift |
| Settings, language, confirmation and no-content artwork | Settings, English interface, notification badge preference, document access, account deletion and sign-out. Empty lists use the travel illustration. | People.swift, TatiApp.swift |

Search, destination detail, saved works, drafts, resubmission and private itineraries extend the supplied boards. Review decisions and recorded transaction states are reflected after backend writes. Errors use native modal alerts. Page-level text is reserved for content, empty states and actual workflow states.
