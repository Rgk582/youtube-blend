# Blend for iPhone and the voting website

Blend finds videos for friends in the same room. On the shared iPhone, each pick starts with why it fits the group. On their own phones, friends decide what to watch.

## Splice

The ready names on the shared phone feed a single weave. During a build it moves. On Picks it rests against the top edge of each picture. Keep the rest of the interface quiet enough to read across a table. Use native SwiftUI on iOS 18 and later and one question at a time in mobile browsers from 320 CSS px.

## Tokens

Follow system appearance, dark first. Graphite gives the filaments room to cross without tinting video imagery. Room backs the page, list and action area. Sheet backs sheets, fields and secondary controls. Ink is primary text, Quiet is status, helper text, outlines and silver thread. Reserve Alert for errors and destructive roles. Action is the primary fill.

| Token | Dark | Light | Dark on Room / Sheet | Light on Room / Sheet |
| --- | --- | --- | --- | --- |
| Room | #101114 | #F7F8FA | surface | surface |
| Sheet | #202126 | #FFFFFF | surface | surface |
| Ink | #FAFAFA | #141519 | 18.09 / 15.39 | 17.17 / 18.24 |
| Quiet | #C1C1C6 | #50535C | 10.53 / 8.96 | 7.23 / 7.68 |
| Action | #EAF3F3 | #19282C | 16.73 / 14.24 | 14.31 / 15.20 |
| Alert | #FF9893 | #A51D2B | 9.14 / 7.78 | 7.03 / 7.47 |
| Peach | #FF9B72 | #983809 | 9.16 / 7.79 | 6.80 / 7.23 |
| Mint | #78E2D2 | #006458 | 12.23 / 10.41 | 6.67 / 7.09 |
| Gold | #FFDA70 | #735300 | 13.95 / 11.87 | 6.66 / 7.08 |
| Sky | #9EBEFF | #244F9F | 10.13 / 8.62 | 7.34 / 7.79 |
| Lilac | #E5AFFF | #713894 | 10.71 / 9.11 | 7.33 / 7.79 |
| Pear | #BDEB85 | #406414 | 13.83 / 11.77 | 6.48 / 6.88 |
| Rose | #FFACCE | #9C285F | 10.83 / 9.22 | 6.86 / 7.29 |
| Ice | #84E4FF | #00617C | 13.06 / 11.11 | 6.59 / 7.00 |

Ratios to 1 use linearized sRGB with weights 0.2126, 0.7152 and 0.0722 and (lighter + 0.05) / (darker + 0.05). Room on Action gives 16.73 dark and 14.31 light. Keep text opaque on these pairs, never on pictures or ribbons. Require 4.5 for text and 3 for meaningful boundaries and focus. Increase Contrast promotes Quiet text and outlines to Ink. Check pressed and system adjusted states.

Use SF Pro, system design and standard width throughout. Its open counters keep names legible at a distance and its text sizes fit long consent paragraphs. Use the following SwiftUI fonts at Large. Scale custom sizes with @ScaledMetric relative to the indicated style. Use natural tracking, leading and wrapping. Use monospacedDigit only for changing counts and totals.

| Role | Style | Weight | pt |
| --- | --- | --- | --- |
| Blend | .largeTitle scaled | .semibold | 45 |
| Group and Person name | .largeTitle scaled | .medium | 41 |
| Phase, consent, first run, result | .largeTitle | .bold | 34 |
| Recovery, build step | .title2 | .semibold | 22 |
| Every reason | .title3 | .semibold | 20 |
| Video title, section, voter | .headline scaled | .semibold | 19 |
| Controls and inline navigation title | .headline | .semibold | 17 |
| Fields, notices, instructions, links, scores | .body | .regular | 17 |
| State, credit, channel, helper | .subheadline | .regular | 15 |

* Inset content 22 pt each side, 16 below 375 pt. Space related lines by 4, controls by 8, row interiors by 12 vertically, paragraphs by 16, sections by 24 and picks by 32. Start first run copy 32 below Blend. Keep system sheets, fields and forms native. No custom shadows, gradients, glass or enclosing cards. Square picture edges.
* Full width primary Button uses a Capsule filled Action, Room label and minimum height 54. Secondary uses Sheet, Ink label and 1 pt Quiet capsule stroke, minimum 44. Pad 16 horizontally and 10 vertically. Allow buttons to grow, switching to radius 16 for multiline labels. Plain actions use Ink, destructive actions Alert and links underlined Ink. Disabled actions lose the fill and use Quiet text with a system separator. Use a 2 pt inset contrasting stroke for press and native visible focus. Do not dim labels.
* SF Symbols use matching text scale. gearshape is the only custom icon without text, labeled “Settings”. Use plus with “Add Person”, square.and.arrow.up with “Share Link”. Hide redundant symbols from accessibility. System supplies Back chevrons, disclosures and progress indicators.
* Keep every control and link at least 44 by 44 pt. Use safeAreaInset for bottom actions, never an overlay. At insufficient height or accessibility sizes move the action into the scroll content. Through .accessibility5, allow unlimited wrapping, stack name above state and buttons vertically, put the switch after its full label and move long navigation titles into the body as headings. Use ViewThatFits before collision. No text shrinking. Scroll focused fields above the keyboard. Honor Bold Text, Full Keyboard Access, visible focus, Return to submit valid input and Escape to cancel.
* VoiceOver follows reading order. Combine name and state in each roster. In Picks read “Why this pick”, the reason, title, channel and “Opened” when applicable. Keep the button separate with label “Open in YouTube, {title}”. Hide redundant thumbnails. Label the code “Scan to vote” and give the URL, share and local vote actions separate stops. Focus the new heading on navigation and the next pick on return in single mode. Announce changes to finished counts, rounds, errors and results once. Read the disclosure before Start Voting. Announce “Checking the winner…” once while waiting, then only the verified outcome, error or end notice, even away from Voting. Never speak stale names. Reduce Transparency uses opaque Room and Sheet with system bar adaptations.

## Ribbons and identity

Read AppModel.people in saved order, including unavailable records. Slot zero is Peach, then Mint, Gold, Sky, Lilac, Pear, Rose, Ice. Repeat modulo eight. Resolve by record ID against this snapshot on each change, including deletion. Never hash names or compact the palette to ready positions. Color ready names on Group and Person, use Quiet for unavailable names. Always print name and state. The eight colors retain at least 6.01:1 against both surfaces in full severity Machado protan, deutan and tritan simulations (linear RGB matrix, clamp channels before measuring). Sky and Lilac can converge under protanopia, Peach and Gold under deuteranopia, Mint and Ice under tritanopia. Keep row order, aligned origins, written reasons and status text in monochrome too. With Differentiate Without Color use Ink labels and Quiet fibers, preserving positions. Hide all thread drawing and marks from accessibility and hit testing.

### Drawing contract

Use a SwiftUI Shape for one open filament Path and Canvas for the batch. Coordinates below are points, y downward. Scale x coordinates by available width divided by reference width. Draw each bundle in order, each with k strands indexed j from zero, u = 2j/(k−1) − 1. Stroke 1.15 pt, butt caps, no fill, opacity 0.82 − 0.50u². Composite strokes directly on opaque Room with screen in dark appearance and multiply in light, confined to the drawing rect. Increase Contrast uses 1.35 pt and opacity 1 for all strands. Do not blend text. Never bind width, length, opacity, count, position, duration or color share to affinity, votes, watch time or rank. All participants in a drawing use identical parameters apart from their ordinal and color.

**Group.** Use a scrollable VStack of full width NavigationLinks. Measure name centers with anchors in the same coordinate space as the Canvas. For up to four saved rows use 110 pt minimum rows with name centered about 44 down and state plus disclosure below. Reserve the trailing 52% of screen width to the edge for the weave, separated from text by 12. For five or more use 82 pt minimum rows and 28 pt names relative to .title. Only ready rows emit. For n ready, index i in saved ready order, let y be this name center, Y the last ready center + 36 (compact rows + 20), d = min(32, 96/(n−1)). In a 202 wide reference rect, a = y + 21u, b = Y − id + 21u. Draw M(0,a) C(176+28u,a 18+28u,b 202,b), k = 29. Extend the drawing area below the last ready row if needed. Two cross once, three exit at offsets 0, 32, 64 above Y, five at 0, 24, 48, 72, 96. At eight and beyond retain every origin, using the same 96 pt spread and palette recycling. Never collect excluded people into the weave. Below two omit it. Settle new geometry once from 8 pt below over 600 ms ease out, then stop. Remove obsolete paths immediately.

If any name or state does not fit the leading column or at accessibility sizes, give all rows full width with state below, disclosure trailing and unrestricted height. Move the weave after the roster before Add Person. Use the Building drawing frozen at t = 0, 160 pt high with y scaled by 160/236. No text behind it.

**Building.** Center the full bleed 390 × 236 reference drawing and wrapping step label as one vertical group, 46 apart. Use the same ready order with k = 33. Set a = 118 + 82(2i/(n−1) − 1) + 29u and b = 118 + 72 sin(2πt/4.4 + 2πi/n) + 29u. Draw M(0,a) C(170+46u,a 220+46u,b 390,b). Use active elapsed seconds t, starting at zero. TimelineView at 30 fps only while visible and running. Keep phase across steps, stop on exit or interruption. With fewer than two during maintenance show text alone. No tie to progress. Reduce Motion freezes at zero and skips Group settling. Picks never moves.

**Picks.** Place the complete reason in Ink, then 6 pt space, then a 346 × 48 reference band spanning the content width, then the image flush below. Keep height 48. Use only QueueItem.named, the ordered IDs from the explanation producer, for the person colors in this band and the corresponding words. Never scan the string for identity. To tint names, use QueueItem.reason, the ordered text parts of the approved explanation. A part with a person is exactly that person's name. Color those parts and leave the rest Ink. Never search the text. Keep duplicate names verbatim.

For each strand set b = 48 − a. Draw M(0,a) C(86+33u,a 87+33u,b 173,b) C(259−33u,b 260−33u,a 346,a). This reverses the strand order twice.

* One ID uses its color throughout, k = 31, a = 24 + 20u.
* Two in text order use k = 15 each, a = 12 + 24i + 10u.
* Three or more use equal lanes of height h = 44/n, k = max(3, round(30/n)) each, a = 2 + (i + 0.5)h + 0.42hu. For more than eight use equal width consecutive color intervals along every strand of the one ID geometry instead, in text order, to avoid subpixel lanes.
* Empty named always uses a single continuous Quiet silver fold, k = 31, a = 24 + 20u. Same path, shade, strand count and size on every generic or counted reason. No personal tint, mark, count encoded in the art, random seed or animation. If permissions or IDs are stale, clear text and art together and use the generic copy and silver fold until validated.

Cache normalized paths by geometry, layout and display scale. For Picks reuse a bounded in-memory cache of rendered opaque bands keyed by geometry, ordered palette slots, width, scale, appearance and accessibility settings. Share one neutral rendering per environment. Never retain names, scores or thumbnails in these entries. Clear affected entries on privacy and roster changes before displaying the next frame. Use LazyVStack, avoid per-row timelines and avoid recompositing strands during scrolling. Profile 30 rows at device refresh rate. Draw everything natively without bundled art.

### Remaining surfaces

Group, the active build, Picks and the host invitation use ribbons. First run, opening, all Add Person steps, Person, Rename, deletion, Settings, recovery, notices, other voting phases including draw and winner, and the entire website have none. Use leading headings, body paragraphs, Quiet secondary lines and native sections. Pair errors with one nearby recovery action before any secondary way out. Keep pending and group change notices inline above current content. Use native ProgressView with copy for waits outside Building. Align Person’s name with Rename, then state and explanation, then a separate switch section, secondary Reconnect and plain destructive removal. Consent keeps its final action after all links.

## Routes and notation

Read AppModel and its vote controller from the environment. The model owns store observation, maintenance, generation checks and handoffs. Bind views to its state and invoke its actions without separate store reads or a second poller.

One NavigationStack starts at the group, titled “Blend”. Every saved ready person participates. There is no selection mode or tab bar.

* A person pushes “Person”. “Settings” pushes Settings. Back or edge swipe returns to the list. Rename opens a sheet. Forget returns to the list. Delete All Data returns to the empty group.
* “Add Person” presents one large sheet with its own NavigationStack. Name pushes consent. Back edits the name. Consent starts system authentication, then the same sheet shows fetching and completion. “Done” returns to the list. “Cancel” or swipe down discards uncommitted input. Reconnect and name authorization reuse the flow from Person and return there. Never stack app sheets.
* “Blend” pushes the build view. Back cancels it. Success replaces it with “Picks”. Back returns to the group. “Start Voting” pushes “Voting” in this stack. All host phases replace content there. Back leaves the vote running. Replace Start Voting with “View Voting” on Picks and expose that same return action on the group while a session exists. Keep a single session in memory. Clear its return action on end or expiry. Keep the outcome available until end or expiry. If the group invalidates the picks, end voting and show the notice on the current screen. A name switch alone leaves voting open. Quitting loses the in-memory host key. After 24 hours from creation the vote can no longer be opened and its data is deleted.
* External links return to the same step. Google owns its system sign-in. ShareLink uses the system share sheet. Voters open the shared URL in a browser, including the host using Safari. Read the current phase before showing Join Voting. Resume the saved voter, show a completed outcome without joining or show the ended message as appropriate.

Frames show 375 pt portrait unless marked otherwise. Brackets mean actions, angle brackets indicate navigation, parentheses indicate system UI, and vertical spacing is schematic. Sam, Jo, Lee, Ana and sample video text are fixtures only. Braces in copy substitute live values. Use sentence case for messages and title case for titles and buttons.

## Group

Show who will influence the next picks and make the next handoff obvious.

~~~text
Blend                       (gear)

People
Sam                  ~~~
Ready >                 ~~~
Jo                   ~~~   ~
Ready >                 ~~~ ~
Lee                  ~~~~~~XXX~~
Ready >                     ~~~~
Ana
Needs sign-in >
[+ Add Person]

Only people marked Ready take part.
             [ Blend ]
~~~

Use the Group stack of NavigationLinks in stable saved order, keyed by AccountRecord.id. Use displayName, falling back to “Unnamed Person” if empty. Repeated labels are valid. For collisions append a local ordinal to the name in the list, detail and confirmation only, for example “Sam (2)”, in saved order. Never use it for identity or explanations. No account photos, addresses or raw channel identifiers.

| State | Row | Person detail text |
| --- | --- | --- |
| ready with valid profile and current consent | Ready | “Blend can include you in this group.” |
| refreshDue | Refreshing with ProgressView while active | “Blend is updating your taste summary.” |
| temporarilyUnavailable | Temporarily unavailable | “Blend couldn’t update your taste summary. Try again when you’re online.” |
| needsSignIn | Needs sign-in | “Sign in with Google again to join the group.” |

Replay incomplete deletions before showing records. While waiting use ProgressView with “Opening Blend…” on Room. On launch, foreground and before building, run maintenance. Purge expired data before use. Refresh missing or older than 25 days with a valid token. A temporary failure can leave a valid summary ready. Expired data is never a fallback. Lost authorization immediately removes eligibility. Use AppModel.members as the participation source. For widened consent exclude the record and show “Needs sign-in” with “Blend has changed how it uses your data. Review the changes and sign in again.”

With at least two ready, enable Blend. Show the participation note only when someone is excluded. With fewer, replace the note with “One more person needs to be ready.” or “Two people need to be ready.” Disable Blend, promote Add Person and append one line per unavailable person in list order. Use “{name} needs to sign in.”, “{name} is still refreshing.” or “{name} is temporarily unavailable.” Keep these personal lines on the group screen. Never call the scorer below two.

### First run and empty group

Get the first person started without an onboarding sequence.

~~~text
Blend                       (gear)

Who's Watching?

Add yourself, then pass the phone
to a friend. Blend needs two people
to pick videos for the group.

          [ Add Person ]
~~~

Use a leading VStack in ScrollView in place of the list. Heading “Who’s Watching?” Use the same screen after the last removal. Put any deletion notice first. No disabled Blend button here.

## Add Person

### Name

Let the person holding the phone choose the label the room will see.

~~~text
Cancel       Add Person

Your Name
[ Name                          ]
Everyone using this phone can see
this name.

           [ Continue ]
~~~

Use Form, TextField with persistent label “Your Name”, prompt “Name”, words capitalization, autocorrection off, .submitLabel(.continue). Trim outer whitespace. Disable Continue for blank input. Return and Continue have identical behavior. Keep drafts in memory only.

### Consent

Give this person control before Google opens. ScrollView with a leading VStack, full width Link rows and the primary action last in reading order. No preselected consent, scroll timer or consent inferred from sign-in alone.

~~~text
< Back     Your Data       Cancel

Sam, before you sign in
[reading text below]

YouTube Terms of Service
Google Privacy Policy
Blend Privacy Policy

    [ Agree and Continue ]
~~~

The complete add copy follows, in order. The heading is “{name}, before you sign in”. The last three lines are links.

> Blend uses YouTube API Services to read your channel name and ID, liked videos, subscriptions and playlists, including the videos in them. Blend can’t change your account.
>
> Blend uses this information to make a taste summary and pick videos for the group. It never shows your lists to anyone.
>
> Your Google sign-in stays in this iPhone’s Keychain. Blend keeps your sign-in and taste summary on this phone until you remove them. It refreshes the summary and stops using it after 30 days if it can’t refresh it.
>
> The owner of this phone can include you in a blend with any group on this phone, even when you’re away.
>
> A pick can say why it fits the group and show your name next to a channel or topic. Your name is on for picks unless you turn it off. You can change Show My Name on Picks by tapping your name.
>
> When the phone's owner starts a group vote, the videos picked for the group (video ID, title, channel name, thumbnail link and their order) are sent to Blend's voting website, where anyone with the vote link can see them. Nothing else about you is sent.
>
> Only the phone’s owner sees the names voters type.
>
> To remove your data, tap your name and choose Forget This Person. You can also remove Blend’s access in your Google Account.
>
> Google may warn you that it hasn’t verified Blend.
>
> By tapping Agree and Continue, you agree to this use of your data and the YouTube Terms of Service.
>
> [YouTube Terms of Service](https://www.youtube.com/t/terms)
>
> [Google Privacy Policy](https://policies.google.com/privacy)
>
> [Blend Privacy Policy](https://rgk582.github.io/youtube-blend/privacy.html)

This is consent text version 1. Apply C2 and C3 to later changes. Show My Name on Picks starts on for each new person. “Agree and Continue” stages the text version and date for this person. Commit only on successful identity verification and save. Cancel gives no new permission. Reuse this text on reconnect, showing “Your name is currently on for picks.” or “Your name is currently off for picks.” in place of the default sentence when identity is retained. A wider use requires new explicit consent and a matching sign-in before any reuse.

### Sign-in, loading and result

Keep the phone with the person until Blend confirms success.

~~~text
Cancel       Add Person
       (system Google session)

Cancel       Add Person
       (progress indicator)
   Making your taste summary...

             Add Person
          Sam is ready.
You can pass the phone back now.
              [ Done ]
~~~

Retry pending revocations once before sign-in without blocking it on failures. Use the ephemeral Google system session, read only, with offline access. Show “Waiting for Google…” until it returns, then “Making your taste summary…” during snapshot and save. Use ProgressView and Text. Cancel abandons uncommitted work and ignores late results. Finish an atomic save before allowing dismissal. Success heading “{name} is ready.” with the sentence and Done above. Reconnect success returns to Person with “{name} is ready.”

For a duplicate channel, interrupt before writing with a native alert titled “Update {name}?” using the stored name. “This channel already belongs to {name} on this phone. Keep their name and settings and update their taste summary?” Actions “Update” and “Cancel”. Cancel discards the new grant and draft without revoking the shared grant. Update keeps the original record and preferences. Use AppModel.add with confirmUpdate before committing. A later duplicate resolved by maintenance silently keeps the newer sign-in and removes the stale row without revoking access.

~~~text
Cancel       Add Person

No YouTube Channel
This Google Account has no YouTube
channel. Choose another account.

       [ Choose Account ]
~~~

Use the same sheet, heading, message and one recovery button below. Cancel always returns to the presenting screen. Retry sign-in from the consent step when consent is required. Never display service error strings.

| Condition | Heading | Message | Action |
| --- | --- | --- | --- |
| Google canceled | Sign-In Canceled | “You didn’t finish signing in.” | Try Again |
| No channel | No YouTube Channel | “This Google Account has no YouTube channel. Choose another account.” | Choose Account |
| Mismatch, including name permission | Different Channel | “Choose the Google Account you used for {name}. Nothing changed.” | Choose Account |
| Network | You’re Offline | “Check your connection and try again.” | Try Again |
| Rejected credentials | Sign In Again | “Google no longer accepts this sign-in.” | Sign In |
| Quota | Daily Limit Reached | “Blend has reached its YouTube request limit. Try again tomorrow.” | Done |
| Server or snapshot error | Couldn’t Load Your Videos | “YouTube didn’t return your data. Try again later.” | Try Again |
| Other authentication error | Couldn’t Sign In | “Blend couldn’t finish signing in with Google.” | Try Again |

Done dismisses. Choose Account, Sign In and Try Again restart the failed flow. For failures after consent reset, preserve the reset. Never claim the old account survives a reset.

## Person

Let anyone reduce disclosure or remove a record. Only the account holder can authorize showing their name.

~~~text
< Blend        Person

Sam                       Rename
Ready
Blend can include you in this group.

Show My Name on Picks       (on)
Only you can turn this on. Anyone
using this phone can turn it off.

[ Reconnect ]
[ Forget This Person ]
~~~

Use Form, Section, Button and Toggle. Substitute the group state copy. For temporarily unavailable add “Try Again” to run maintenance. Hide Reconnect during active refresh. For changed consent replace Reconnect with “Review Changes” leading to consent. Reconnect otherwise opens consent for this record. Require the existing channel when present. On mismatch preserve the original record and switch.

~~~text
Cancel         Rename          Save
Your Name
[ Sam                            ]
~~~

Reuse the name field and validation, prefilled. Save calls rename and refreshes visible names and eligible explanations immediately. Cancel leaves the name alone.

~~~text
       Show Your Name on Picks?
Sign in as Sam to let Blend show
your name with a channel or topic.
        [ Sign In ] [ Cancel ]
~~~

* Off applies immediately through setShowName(false). No prompt. Replace affected reasons before returning control. Off hides the person only in explanations. The group still shows the typed name.
* On presents the alert above with “Sign in as {name} to let Blend show your name with a channel or topic.” Keep the toggle off while setShowName(true) verifies a fresh matching Google sign-in. Show “Checking your account…” during verification. On success return with the toggle on and announce “Your name can appear on picks.” Cancel or failure keeps it off. Reuse sign-in errors. Never ask for two sign-ins for one toggle.
* Without a channel ID, disable enabling and show “Reconnect before turning this on.” First allow automatic refresh with a valid token. Manual reconnect without an ID requires the alert “Start Over?” with “Blend can’t verify the previous channel. Starting over clears the saved sign-in and settings. Your name will be off for picks.” Actions “Start Over” and “Cancel”. On confirmation clear the old credentials, consent and preferences before fresh consent. If both token and identity are already gone, clear those permissions automatically. No prior permission carries over.

### Forget and Delete All Data

Confirm scope before removing anything. Use a destructive Button followed by a confirmation sheet with a visible title and message. Cancel is always safe.

~~~text
       Forget Sam?
Remove Sam's sign-in and taste summary
from this iPhone and
ask Google to remove Blend's access?
       [ Forget This Person ]
       [ Cancel ]

       Delete All Data?
Remove everyone's sign-ins and taste
summaries from this iPhone and
ask Google to remove
Blend's access for everyone?
       [ Delete All Data ]
       [ Cancel ]
~~~

Use “Forget {name}?” and “Remove {name}’s sign-in and taste summary from this iPhone and ask Google to remove Blend’s access?” for one. For all use “Delete All Data?” and “Remove everyone’s sign-ins and taste summaries from this iPhone and ask Google to remove Blend’s access for everyone?” Append “This can’t be undone.” to both.

Keep the confirmation surface up until local deletion and list reconciliation complete. Use a native sheet with the same buttons for both operations so the asynchronous commit can finish before dismissal. In an existing sheet push the confirmation step within its stack. Cancel dismisses only this step. Replace actions with “Removing data…” and ProgressView during the local commit. Block interactive dismissal and Back only during that commit. Remove affected names and picks before showing the group again. Do not wait for a successful network retry to acknowledge local removal.

~~~text
Blend                       (gear)
Removed from this phone. Access
removal at Google is pending
[ Google Account Permissions ]
[ Done ]
~~~

Use a leading inline section above the returned list or empty view. Announce once. No names or account data. Done dismisses the notice only. Link to [Google Account Permissions](https://myaccount.google.com/permissions).

| RevocationNotice | Exact message | Link |
| --- | --- | --- |
| nil, revoked or already invalid | “Removed from this phone.” | None |
| pending | “Removed from this phone. Access removal at Google is pending” | Google Account Permissions |
| removeManually | “Removed from this phone. Remove Blend’s access in your Google Account.” | Google Account Permissions |

Retry pending removal on launch and before sign-in. Drop the pending item at the earlier of identity expiry and seven days, then show manual removal. Also use manual removal on rejection or a failed one-time attempt without channel ID. If a matching channel signs in again, clear its unresolved retry and obsolete notice. A single delete-all result must surface any manual action first. Never infer successful revocation from an empty group.

## Building the Blend

Show the actual work during the expected 5 to 30 seconds and keep Back available.

~~~text
< Blend      Building the Blend

      (moving ready ribbons)
       Finding recent videos…

~~~

Use the Building Canvas and centered Text in ScrollView. Bind directly to buildState.running in updatingSummaries, findingVideos and choosing order. Announce each actual step once. Show “Updating taste summaries…” while maintaining accounts, “Finding recent videos…” while fetching uploads and metadata, then “Choosing videos for the group…” while ranking. Omit unused steps. No fabricated percentages or countdown. Back cancels the build and ignores late results. Revalidate membership before presenting a result.

~~~text
< Blend      Building the Blend

No Videos Found
Blend couldn't find any videos
for this group.

[ Try Again ]      [ Add Person ]
~~~

* needsMoreMembers returns to the group with the exact readiness copy and named recovery lines. No scoring.
* empty uses “No Videos Found” and “Blend couldn’t find any videos for this group.” Try Again starts maintenance and rebuilds. Add Person returns to the group and opens name entry. No automatic replay of the failed build.
* Picks includes all returned items, even a single one. Never show relaxation, pool sizes, Blend scores or missing slots.
* Network and quota use the sign-in table’s heading and message. For quota use “Back to Group”. For network use “Try Again”. Server or other failure shows “Couldn’t Build the Blend” and “Blend couldn’t load videos from YouTube. Try again later.” Offer “Try Again” and “Back to Group”. On lost authorization rerun membership checks and rebuild for remaining eligible people or return to the group.

## Picks

~~~text
< Blend           Picks
Videos from YouTube

Sam and Jo both follow OK Go
~~~~~~~~~X~~~~~~~~~~~~X~~~~~~~~~
[      full width 16:9         ]
OK Go – The One Moment – Official Video
OK Go
Opened
[ Open in YouTube ]

Matches this group's taste
       (silver fold)
[      full width 16:9         ]
How Telescopes Work
Night Sky
[ Open in YouTube ]

(Start Voting sheet)
Blend sends each video ID, title,
channel name, thumbnail link and
the order of the picks to Blend's
voting website. Anyone with the
vote link can see them.
Only the phone's owner sees the
names voters type.
[ Start Voting ]
       (bottom safe area)
[ Play All in YouTube ]
~~~

The two rows illustrate separate disclosure treatments. When privacy applies to the group, every row uses silver. Use ScrollView with a lazy stack of all 1 to 30 picks in Blend order keyed by video ID. Pin Play All as primary. Keep Start Voting in the trailing toolbar at every scroll position. It opens a cancellable sheet without sending data. Put the disclosure immediately before the bordered Start Voting button. Use the exact text above plus “Blend doesn’t send your saved names or the reasons for these picks.” Only on tap, freeze all picks in order with their queue generation and send the first 1 to 15. Never start with an empty list. The sheet button is the only action that sends data.

Lead every row with the reason and band described above. Use a full content width 16:9 slot, aspect fit without cropping, no overlays or corner rounding. Leave 12 below the picture, 4 between wrapping title and channel and 12 before the full width secondary open button. Put “Opened” in Quiet above the button when applicable. Keep the button available for repeats. No row tap. At accessibility sizes keep the same single column, let names and titles wrap freely and move Play All into the scroll above the credit. Never collapse the reason to an icon. Use AsyncImage with the supplied thumbnailURL from YouTube (medium, then default). Reserve space while loading, collapse missing or failed images, never construct URLs. Thumbnails are the only editorial imagery throughout. Never download, cache or serve video.

~~~text
< Blend           Picks
Matches this group's taste
       (silver fold)
[      full width 16:9         ]
How Telescopes Work
Night Sky
[ Open in YouTube ]
[ Open Next in YouTube ]

< Blend           Picks
You've opened every pick.
... rows ...
... toolbar invitation ...
[ Start Voting ]

< Blend           Picks
Couldn't open YouTube. Try again.
[ Open in YouTube ]
~~~

* Open in YouTube calls UIApplication.open with https://www.youtube.com/watch?v=<videoID>. The universal link goes to the YouTube app or Safari. Mark “Opened” only on success for this list session, including the winner. A handoff says nothing about viewing. On failure keep the original action enabled with the inline error above.
* Use https://www.youtube.com/watch_videos?video_ids=<id1>,<id2>,... from the first unopened through the end in order, capped at 50. On success mark every pick sent as “Opened”. On failure mark none from the playlist attempt. No automatic next action on return.
* Only if the playlist call returns false, Play All opens the first unopened single link. Continue one at a time. On foreground revalidate, scroll to the next unopened row and show “Open Next in YouTube” as the primary safe area action. It opens that pick once per tap. Keep ordinary row actions. Replace Play All with this continuation while active, moving it below that row at large sizes. When exhausted replace the bulk action with “You’ve opened every pick.” Keep voting and all rows.
* Allow age restrictions and videos with embedding disabled. Use the planner’s public, processed, region, live, upcoming and 60 second eligibility rules. Let YouTube handle any age check.

### Changes to the group

~~~text
< Blend           Picks
(progress) Updating picks...

< Blend           Picks
The group changed. Blend updated
the picks.
[ Play All in YouTube ]
... list ...

< Blend           Picks
No Videos Found
Blend couldn't find any videos
for this group.
[ Try Again ]      [ Add Person ]

< Blend           Picks
One more person needs to be ready.
[ Back to Group ]
~~~

AppModel observes PeopleStoring.changes, expiry and authorization. Revalidate on foreground and before bulk, next, individual and voting actions. Remove invalid rows, names, accessibility labels and cached scores immediately. On removal, expiry or lost access show “Updating picks…” while rebuilding for eligible people. Replace atomically, keep Opened by surviving ID and announce the notice above once. Never open a replacement for a tapped row that vanished. Rename or a changed name switch rewrites reasons immediately without a rebuild. Below two clear the list, stop scoring and use the readiness sentence above or “Two people need to be ready.” Back to Group returns to named recovery. For zero results reuse the build recovery actions. Never reuse invalid picks after a failure. If a vote is open, apply the group change rule below before presenting updated picks.

Render QueueItem.explanation verbatim after validation by the queue owner. Use a channel or broad topic only. Examples include “Sam and Jo both follow {channel}” and “Matches Sam and Jo's {topic} likes”. If anyone has names off and the group has at most three members, use exactly “Matches this group's taste”. For larger groups with names off use “{count} of you follow {channel}” for two or more followers, otherwise “{count} of you are into {topic}” for two or more topic fans with a readable label, otherwise the generic sentence. In both group sizes every pick has empty named when anyone hides their name. Never isolate a private person, mix names with anonymous counts or surface a singleton. Use the generic sentence when disclosure is uncertain. This required aggregate wording is the only audience count in reasons. No statistics, raw lists or statements that expose a specific like.

## Voting on the host phone

~~~text
< Picks           Voting
(progress) Starting voting...

< Picks           Voting
Swipe Round
Scan to vote.
          +-------------+
          |   QR code   |
          +-------------+
https://vote.ryanhq.me/s/{code}
[ Share Link ]  [ Vote on This Phone ]

Voters             0 of 0 finished
Waiting for voters.
[ Close Swipe Round ]
[ End Voting ]

< Picks           Voting
Swipe Round
... same invitation ...
Voters             1 of 2 finished
Sam                      Finished
Sam (2)               In progress
[ Close Swipe Round ]
[ End Voting ]
~~~

Use one plain List. Center the phase heading, invitation and QR. Put Share Link and Vote on This Phone side by side with 8 pt between, then Voters with the count trailing and 52 pt minimum rows. Place a 26 by 3 pt horizontal mark 12 before each Ink name. Assign marks strictly by join position starting at Sky, then Lilac, Pear, Rose, Ice, Peach, Mint, Gold and repeat. Voters type their own names. Never match a voter to a saved person or use a saved color assignment. Keep marks stable through fresh sets and rating. At accessibility sizes stack invitation buttons, count below Voters, state below each wrapping name, totals below titles, and all actions in the scroll. Preserve QR quiet space and fit the available width. Use the same stack whenever a long name or URL needs it.

Frame the invitation with two still bundles flowing from each edge, clipped 12 pt short of the white square. Use Quiet before anyone joins, then the first two voter marks in join order, one bundle with one voter. Never read saved identities. Leave the winner free of ribbons so no mark suggests who voted for it.

Center the exact session URL as a QR code via CIFilter.qrCodeGenerator, black on white (21:1), integral module scale near 220 pt, no interpolation, four clear modules on each side. Keep the complete selectable URL wrapping below, even if generation fails (“Share the link to invite voters.”). ShareLink with square.and.arrow.up and “Share Link” opens the system activity view with only that URL. “Vote on This Phone” opens the same page in Safari. If it fails show “Couldn’t open Safari. Share the link instead.” Keep the invitation through both rounds for late arrivals. Use “Voters” as the roster section heading. The QR is functional data. Follow Apple’s activity-views.md › Best practices, “Use the Share button to display an activity view.”

Show “{finished} of {joined} finished” followed by stable join order, numbered duplicates and text marks as above. Finished means a saved answer for every current item. No individual choices. Preserve position on unchanged versions. Never close automatically. Put the primary round button in safeAreaInset, with “End Voting” as a separate destructive action available throughout the session, including transitions and results. At large sizes use in-flow buttons. Disable only the pending action. End Voting remains available during a close, a new set, a draw, verification or a connection problem.

One VoteSessionController polls every 2 seconds on every screen while the app is active and the session is live. Ignore lower versions and responses for ended or replaced sessions. On foreground wait for PeopleStoring.maintain(), apply changes, check expiry, then fetch current state. Never act on an earlier poll during maintenance.

VoteSessionController observes PeopleStoring.changes throughout. Before creation, either candidate send and any winner opening, require the snapshot’s generation and at least two ready people. A failed check, forgetting a person, expiry of their data or lost authorization ends voting. Drop the snapshot and pending result immediately, cancel any draw, open nothing and ask the server to end the vote on a best-effort basis. Show “Voting ended because the group changed” in place of the ballot or inline on the current screen, with “Back to Group” on Voting. On receiving the end, voter pages show “Voting has ended”. Changing Show My Name on Picks alone only updates local reasons.

Send the current round with close and candidate requests. Every phase change increments it. An older request returns current state without changing it. On a future round conflict refresh the view. Never replay a close against a new round. End Voting takes no round and can safely repeat across phase changes.

~~~text
< Picks           Voting
Swipe Round
Nobody has answered yet. Wait for
an answer or end voting.
[ Close Swipe Round ]
[ End Voting ]

        Close Swipe Round?
Some voters haven't finished.
Only answers already in will count.
[ Cancel ] [ Close Swipe Round ]

< Picks           Voting
(progress) Getting 15 fresh picks...
[ End Voting ]

< Picks           Voting
Swipe Round
Nobody voted yes. Here are 15
fresh picks.
... invitation and reset roster ...
[ Close Swipe Round ]
[ End Voting ]

< Picks           Voting
Rating Round
... same invitation ...
Voters             2 of 3 finished
Sam                      Finished
Jo                       Finished
Lee                   In progress
Missing ratings count as 5.
[ Close Rating Round ]
[ End Voting ]

        Close Rating Round?
Some voters haven't finished.
Each missing rating counts as 5.
[ Cancel ] [ Close Rating Round ]
~~~

* Refuse a swipe close with zero answers, including zero voters. Keep the set, show the inline refusal above and announce it. Any saved answer, including No, qualifies. Confirm incomplete rounds with the native alerts above. When everyone finished, close on tap. Show “Closing round…” until acknowledged. Only rating can close with all answers missing. Count everyone joined at close, including late voters, with 5 for each missing rating.
* Rank positive candidates by Yes count then earlier Blend position. Three or more advance the top three, two advance both, one wins immediately. At zero in the first set, send positions 16 through 30 from the same snapshot, or as many as remain, once in needsCandidates, retaining voters and clearing all answers. Use actual counts in “Getting {n} fresh picks…” and “Nobody voted yes. Here are {n} fresh picks.” For one use “Getting one fresh pick…” and “Nobody voted yes. Here’s one fresh pick.” No remaining picks or a second set with no Yes gives noPick. Use the same close labels in both sets. If none remain, show “Checking for more picks…” and submit an empty list to reach noPick. Each nonempty set has 1 to 15 picks. IDs and ranks are unique across sets, with every second set rank after the first set.
* Highest rating total wins. Show totals only in result, one per finalist, including the winner. Omit the totals section for a direct win. Use the shared draw below for equal highest totals.

~~~text
< Picks           Voting
Coin Flip
Heads    A Night at the Observatory
Tails    How Telescopes Work
             (Heads)
[ End Voting ]

< Picks           Voting
Dice Roll
1 or 2   A Night at the Observatory
3 or 4   How Telescopes Work
5 or 6   The Moon
                (4)
[ End Voting ]

< Picks           Voting
Winner
The die landed on 4.
Videos from YouTube
[      full width 16:9         ]
How Telescopes Work
Night Sky
[ Open in YouTube ]
Final Scores
A Night at the Observatory     24
How Telescopes Work            24
The Moon                       24
[ End Voting ]

< Picks           Voting
No pick this time
Nobody voted yes.
[ Back to Picks ]
[ End Voting ]

          End Voting?
Everyone will lose access to
this vote.
[ Cancel ] [ End Voting ]

< Picks           Voting
Voting has ended
[ Back to Picks ]
~~~

Use the public result fields only. Lead with Winner and the draw sentence if applicable. Use the Picks picture and title stack with a primary open button, then Final Scores with trailing aligned totals and plain separators. Keep End Voting separate below. Show verification, error and expiry notices inline on the current screen even away from Voting. If a result arrives while inactive or during foreground maintenance, keep it pending and unhandled. Show “Checking the winner…” on return. After maintenance and group checks, discard the session and pending result at expiresAt, show “This vote has ended” and open nothing. Otherwise fetch state again. Only a fresh result can release a pending winner. During connection loss keep waiting. A different phase replaces the pending result.

For every result verify the winner’s video ID against the frozen snapshot. On mismatch show “Blend couldn’t verify the winner.” with “End Voting” and no open action. For a verified result present any draw, then recheck activity, expiry, group and session before opening. If interrupted while inactive, repeat the pending checks. Mark the automatic attempt handled immediately before calling the single link, even if the call fails. Never repeat it on poll, Back, return or view reload. Keep “Open in YouTube” for manual use while valid. Voters always open manually.

For noPick show the message above without opening anything. Back to Picks pops the host view. End Voting always uses the alert above. On confirmation suppress winner opening immediately, show “Ending voting…” and send end regardless of phase or competing requests. Show “Voting has ended” on success. Remove the invitation, winner link and round controls on end or expiry.

~~~text
< Picks           Voting
Couldn't start voting.
[ Try Again ]

< Picks           Voting
You're offline. Reconnecting...
... last confirmed roster ...
[ End Voting ]

< Picks           Voting
Couldn't close the round.
[ Try Again ]
[ End Voting ]
~~~

Use inline Alert text. Creation failure uses the first frame. For interrupted reads use “You’re offline. Reconnecting…” or “Couldn’t update voting. Reconnecting…” over retained content. Pause round changes until a successful read. Accept End Voting even offline and send it as soon as connected. On 429 in the app or browser, show “Too many requests. Retrying…” in Quiet without blocking navigation or stealing focus. Back off and retry automatically while applicable. Clear the notice on recovery.

Other failed writes use the third layout with “Couldn’t close the round.”, “Couldn’t send fresh picks.” or “Couldn’t end voting.” Try Again checks state before repeating a round action for the same round. Retry end independently of the round. Never show a false close or end. Back remains available.

## Voter page at `https://vote.ryanhq.me/s/<code>`

One responsive document in plain HTML, CSS and JavaScript. No install, account, framework, external scripts, web fonts or cookies. Use “Blend Voting” as the document title. The frames below show 320 CSS px, 16 px side gutters and 288 px of content. Keep one centered column up to 32rem. Use normal document scrolling, safe area padding and no fixed controls. No app navigation bar.

~~~css
:root {
  color-scheme: dark;
  --room: #101114;
  --sheet: #202126;
  --ink: #FAFAFA;
  --quiet: #C1C1C6;
  --action: #EAF3F3;
  --alert: #FF9893;
  --font: system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
  --gap: 8px;
  --inset: 16px;
  --section: 24px;
  --radius: 16px;
  --target: 44px;
}
@media (prefers-color-scheme: light) {
  :root {
    color-scheme: light;
    --room: #F7F8FA;
    --sheet: #FFFFFF;
    --ink: #141519;
    --quiet: #50535C;
    --action: #19282C;
    --alert: #A51D2B;
  }
}
~~~

Use Room behind main, Sheet for fields and outlined choices, Quiet borders, Ink text, Alert errors and Room on Action for primary actions. Yes and No have equal weight. Use a 3 px Ink focus-visible outline with 3 px Room gap around every control and link. Keep outlines clear of clipping. Underline links. Pressed controls use an inset Ink border on Sheet or Room border on Action. Preserve native forced colors. These pairs use the ratios above.

Set body and inputs to 1.0625rem/1.45, phase headings to 2.125rem/1.15 bold, video titles to 1.1875rem/1.25 semibold, utility text to 0.9375rem/1.4, buttons to body semibold. Use normal width system fonts, 999px capsule radius on single line actions, --radius on multiline actions and fields. No voter marks, personal colors, other voters or ribbons in any state. The website never receives a reason. Show only title, channel and uncropped full width 16:9 YouTube thumbnail with nothing over it for a candidate, with “Videos from YouTube” once per video section. Use an empty alt beside the full title. Drop failed images. Use textContent, validated YouTube thumbnail hosts and no referrer. Never expose anyone else’s answers or ratings. Keep candidates and finalists in Blend order. Position labels count items in the current set only. Never print or announce numeric Blend rank, a voter roster or anyone else’s name.

Use a main landmark, one h1 per state, native buttons, persistent labels, form submission on Return and fieldsets with legends. All targets including radio labels at least 44 by 44 CSS px with 8 px gaps. Give primary buttons 54 px minimum height. Use wrapping flex layouts, min-width: 0 on fieldsets and children, overflow-wrap: anywhere, fluid images and no maximum zoom. At 200% text or browser zoom, wrap controls to fewer columns, then stack. Keep focused fields above the keyboard. No horizontal page scroll.

### Joining and returning

~~~text
Loading vote...

Join Voting
Your Name
[                         ]
Only the phone's owner
sees the name you enter.
[ Join Voting ]

Join Voting
Your Name
[                         ]
Enter a name with 1 to 24
characters.
[ Join Voting ]

Join Voting
Joining...

Vote Full
30 people have joined.
There's no room for another
voter.

This vote has ended
~~~

During initial fetch show “Loading vote…”. Use input type text with label “Your Name”, initially empty. Trim and remove controls, validate 1 to 24 characters. On rejection keep the draft, set aria-invalid and focus the field with the error linked via aria-describedby. Accept duplicate names. Only the host roster shows numbered suffixes. Keep the field and replace the submit action with “Joining…” until acknowledged.

Before Join Voting or Vote Full, purge expired localStorage entries on every load and restore this session’s voter key and expiresAt. Before first submission store a random joinId under the session code. Send it with the name and no round. If the response is lost, show “Reconnecting…” and reuse that joinId even after reload. Keep it until the returned key and expiry are stored. Continue with the same voter and saved progress, without a second entry or success screen.

Join during swipe to answer the current set, during needsCandidates to wait for fresh picks, or during rating to rate only. For a new arrival in rating show “The swipe round is over. Rate the finalists.” In result or noPick show the outcome without a form, even if join raced the close and returned 409. Read state without a key in that case. On an ended, expired, invalid or unknown link show “This vote has ended” without retry. Clear this session’s entry on end or 404. Replace expired content even while disconnected when the stored expiry passes.

Keep the text control “Not you? Join with another name” after the main content in every joined state, including review, waiting, errors, draw and outcome. Use the exact sentence as its accessible name. Open a native dialog titled “Join with Another Name?” with “Your saved answers will stay in the vote. You won’t be able to change them from this browser.” Actions “Cancel” and “Join with Another Name”. Cancel or Escape restores focus to the control. Confirm drops only this session’s identity, pending edits and saved view, then reads state without a key. Focus Your Name if joining is open and use a fresh joinId on submission. If full or closed, show Vote Full or the outcome instead. End or expiry dismisses the dialog and removes the control.

Below the form and on joined pages show “This browser saves a key so you can return to your vote. You can’t open a vote once 24 hours have passed since it started. Its data is deleted then, and if that fails the server tries again every hour.”

### Swipe and review

~~~text
Swipe Round
Pick 4 of 15
3 of 15 answered
[       thumbnail        ]
A Night at the Observatory
Night Sky
Videos from YouTube
Would you watch this?
[    No    ] [    Yes    ]
[ Previous ]

Swipe Round
Pick 3 of 15
3 of 15 answered
[       thumbnail        ]
How Telescopes Work
Night Sky
Videos from YouTube
Would you watch this?
[    No    ] [    Yes    ]
Your answer is Yes.
[ Previous ] [ Next ]

Swipe Round
15 of 15 answered
Waiting for the host to
close this round.
[ Review Answers ]

Fresh Picks
Nobody voted yes.
Waiting for fresh picks.

Swipe Round
Nobody voted yes. Here
are 15 fresh picks.
Pick 1 of 15
0 of 15 answered
[       thumbnail        ]
The Moon
Night Sky
Videos from YouTube
Would you watch this?
[    No    ] [    Yes    ]
~~~

Use “Pick {i} of {n}” and “{a} of {n} answered” for 1 to 15 candidates per set. With one pick, go straight to waiting after the first save and keep Review Answers. The question is the legend. Use two equal buttons with aria-pressed and “Your answer is Yes.” or “Your answer is No.” for saved values. Tap, Enter or Space commits and advances after acknowledgement. Optional horizontal swipe on the candidate uses left for No and right for Yes, with the same save path. Ignore vertical pans, multi-touch and gestures starting on controls or browser edges.

Previous and Next traverse available items, omitting unavailable directions. Review Answers starts at the first saved answer. Changes replace the old value until host close. Advance to the next unanswered item when filling gaps. When complete return to waiting after a save, or use “Done” at the end of review. Show the fresh notice on the first new candidate using host count and singular wording. Reset position and progress. Late joiners start with their own empty ballot.

### Rating and review

~~~text
Rating Round
Finalist 1 of 3
0 of 3 rated
[       thumbnail        ]
The Moon
Night Sky
Videos from YouTube
Rate This Video
1 is lowest. 10 is highest.
Missing ratings count as 5.
[ 1 ][ 2 ][ 3 ][ 4 ][ 5 ]
[ 6 ][ 7 ][ 8 ][ 9 ][10 ]
[ Save Rating ]

Rating Round
Finalist 2 of 3
3 of 3 rated
[       thumbnail        ]
How Telescopes Work
Night Sky
Videos from YouTube
Rate This Video
1 is lowest. 10 is highest.
Missing ratings count as 5.
[ 1 ][ 2 ][ 3 ][ 4 ][ 5 ]
[ 6 ][ 7 ][*8 ][ 9 ][10 ]
Your rating is 8.
[ Save Rating ]
[ Previous ] [ Next ]

Rating Round
3 of 3 rated
Waiting for the host to
close this round.
[ Review Ratings ]
~~~

Use “Finalist {i} of {n}” and “{a} of {n} rated” for two or three finalists. Ten native radio inputs sharing one name, in numeric DOM order, inside “Rate This Video”. Make the whole number label tappable. Five columns need 252 px at minimum. Use a grid with minimum cell width max(44px, 2.75rem), at most five columns. Show a checked indicator (star in diagram only) and “Your rating is {score}.” Keep native radio semantics, focus on the visible label, Tab into the group, arrows to change, Space to select. No default. Disable Save Rating until selected. Save explicitly so arrow keys never move the voter to another video. Use the same progression and review rules as swipe. Review Ratings permits edits before close. A pending choice stays local until saved. Missing ratings count as 5 even for someone who never rated.

### Draw, result and end

~~~text
Coin Flip
Heads
A Night at the Observatory
Tails
How Telescopes Work
          (Heads)

Dice Roll
1 or 2
A Night at the Observatory
3 or 4
How Telescopes Work
5 or 6
The Moon
            (4)

Winner
[       thumbnail        ]
The Moon
Night Sky
Videos from YouTube
[ Open in YouTube ]

Winner
The die landed on 4.
[       thumbnail        ]
How Telescopes Work
Night Sky
Videos from YouTube
[ Open in YouTube ]
Final Scores
A Night at the Observatory
24 points
How Telescopes Work
24 points
The Moon
24 points

No pick this time
Nobody voted yes.

Voting has ended
~~~

Use the first winner layout for a direct win. Rated wins include “Final Scores” with “{total} points” or “1 point” for each title. Omit the draw sentence without a tie. Open in YouTube is a real anchor to the single watch URL with rel="noopener noreferrer". No automatic navigation. On a live page, a host end or group change replaces any state with “Voting has ended”. Opening an already ended link or reaching expiry shows “This vote has ended”. Treat the required terminal sentences as status copy.

### Connection and save states

~~~text
You're offline.
Reconnecting...
... last saved content ...

Couldn't update voting.
Reconnecting...

Couldn't join voting.
[ Try Again ]

Saving...

Couldn't save your answer.
[ Try Again ]

Couldn't save your rating.
[ Try Again ]

This round has closed.
... current phase ...
~~~

Poll every 2 seconds while visible. On return fetch immediately. During writes show “Saving…” by the choice and prevent double submission. Keep counts at confirmed values. On an ordinary write failure preserve input and offer Try Again for that action. On 429 keep the page usable and show “Too many requests. Retrying…” in Quiet during automatic backoff. On lost connection pause submission, retain the last confirmed state and reconnect automatically. Reconcile uncertain saves with server state before offering retry. If closed, discard the pending edit, announce the last notice and render the new phase. Never submit an old answer to a new set.

Every response carrying state includes a version. A 204 leaves the page unchanged. Ignore lower versions and all responses sent under a discarded identity, including late join responses. Keep the current round on each vote or rating. Restore accepted sequence numbers before enabling edits. Increment seq separately for each voter, round and video on change. Retry the same value with the same seq. Ignore superseded saves. On a conflicting value at the same seq or a future round rejection, reload state before editing. Show “Your answer wasn’t saved. We reloaded your answers.” or “Your rating wasn’t saved. We reloaded your ratings.” after recovery in the same round. If the round changed, use “This round has closed.” instead.

Keep a persistent polite atomic live region for round changes, counts, connection changes and the final outcome. Use role="alert" once per failed action requiring attention. Keep automatic retries polite. Focus the new heading on phase changes and the candidate heading on advance. Do not move focus on routine polls, replace a focused control on unchanged data or repeat announcements. Keep native focus order, labels and visible action names identical for touch, speech and keyboard. Announce reconnecting, throttling and recovery once per change. Use “Connected.” on recovery. Announce a rejected edit once after reload with its restored value if present. Focus the dialog title on open. Never announce a discarded identity or a stale response.

## Settings

~~~text
< Blend         Settings

To cast to a TV, use the YouTube app.

Group Voting
[storage text below]

Privacy and Terms
Blend Privacy Policy
YouTube Terms of Service
Google Privacy Policy

Remove Access at Google
Google Account Permissions

[ Delete All Data ]

Videos from YouTube
~~~

Use a scrolling Form. Under “Group Voting” show these paragraphs.

> When you start a vote, Blend sends video titles, channel names, thumbnail links, video IDs and the order of the picks to vote.ryanhq.me. Anyone with the vote link can see them. Your Google account data and the reasons for your picks stay off the site.
>
> The site keeps the names voters type, their answers and ratings, the session code, access keys, timestamps and any tie result. Only the phone’s owner sees the names voters type. Each voter sees only their own answers and the final scores.
>
> You can’t open a vote once 24 hours have passed since it started. Its data is deleted then, and if that fails the server tries again every hour. Removing someone from the group ends voting. Each voter’s browser saves a key so they can return. It clears the key when it learns the vote has ended or when the page next loads after expiry.
>
> Cloudflare hosts the site. Blend keeps no request logs or IP addresses. See the Blend Privacy Policy for details about Cloudflare’s logs.

Use the consent links in the order shown. Under “Remove Access at Google” place “Open Google Account Permissions, choose Blend and remove its access. To delete your data from this phone, tap your name in Blend and choose Forget This Person.” Then the same permissions link as the deletion notices. Delete All Data opens the shared confirmation. Omit it when no local people remain.

Use the text credit “Videos from YouTube” once per content section, including results. For a channel used as a fallback name use “Channel from YouTube”. No decorative wordmark or logo. Keep the app name and icon free of the service name.

## Shared draw motion

The only custom motion in Voting explains a tie. Both clients read the same stored result, never drawing locally. For two tied leaders map Heads and Tails to the server’s assigned titles. For three, in ascending Blend rank, map 1 or 2 to the first, 3 or 4 to the second and 5 or 6 to the third. Wrap mappings above a centered 88 pt or CSS px minimum text shape in Ink on Sheet with a Quiet outline. Use a circle for the coin and a rounded square for the die, scaling with text. No image assets.

On a live transition, take 900 ms once. Over the first 700 ms rotate the coin through two half turns about its vertical axis or turn the die through one full rotation in plane, easing out. Reveal only the stored face upright, hold for 200 ms, then show the winner. Keep the result sentence “The coin landed on heads.”, “The coin landed on tails.” or “The die landed on {number}.” with the winning title. Announce both once, hiding the moving shape from assistive technology. A late result load shows the settled result directly. Reduce Motion or prefers-reduced-motion: reduce goes straight to that same text and winner without delay. End, expiry or navigation cancels the animation. Navigation alone never cancels a verified handoff. No sound or loops in Voting. Outside the ribbon and draw rules use system transitions and progress indicators. Under Reduce Motion replace moving progress with its text and scroll instantly. Never animate private text out.

## Implementation checks

These are acceptance tests for the build. Test 2, 3, 5, 8 and 9 ready people, unavailable gaps and long duplicate names. Compare the neutral band pixel for pixel across videos and counted copy. Check a name equal to a channel, an embedded name and a voter with the same spelling. Toggle privacy mid-scroll and inspect the next frame and accessibility tree. Check build cancellation and reduced motion. The wireframes specify intent only.

* On iPhone check 375 pt, narrow and compact height, both appearances, Large through accessibility5, Bold Text, Increase Contrast, Reduce Transparency, Reduce Motion, VoiceOver, Switch Control and Full Keyboard Access. Measure rendered contrast and every target. Test long names, canceled and revised consent, duplicate channels, mismatches, default on, off and verified reactivation, offline deletion and expiry during a handoff. Check hidden names in accessibility output.
* Exercise zero, one and 30 picks, missing thumbnails, long titles, revoked access, fewer than two ready and reordered survivors. Record A7 single, 3 and 30 link destinations, playlist completeness, continuous play and Cast availability on Ryan’s iPhone. Verify both defaults, failed links, next on return, exhaustion and winner opening exactly once. Check that a successful playlist marks every submitted ID Opened and a failed attempt marks only a successful single fallback.
* Scan the QR on a second phone and share the exact URL. Join on the host, reload, join late, try duplicate names and a 31st voter. Inspect payloads for private fields. Test disconnected create, refresh, answer, close, fresh set and end. Confirm empty refusal, incomplete confirmation, manual close even when finished, changed answers, one direct win, two and three finalists, tied third, short and exhausted sets, missing ratings, both draws, no pick, end and 24 hour expiry.
* Compare consent version 1 and Start Voting with the policy. Inspect candidate keys (id, title, channel, thumb, rank only), host names and completion flags, voter isolation and ordered finalists. Check snapshots of 1, 12, 15, 16, 29 and 30, empty initial rejection, empty replacement, duplicate IDs and ranks, and late answers. Test delayed and concurrent closes and end racing close or replacement.
* With a fake service, change the group in every phase, including during foreground maintenance. Check deletion, expiry, lost access, fewer than two ready and a name switch alone. Deliver a result while away, twice, out of order, after end and after replacement. Check a fresh read before opening, no open for expiry or an unknown winner, and End Voting during verification.
* Drop a join response and reload. Confirm one voter. Change identity in each joined state, cancel and confirm, then deliver an old response. Test rating-only entry, read-only outcomes, expiry cleanup, invalid links, reversed edits, restored counters, rejected saves and 429 recovery. Check 30 voters and the host on one network, 1 to 24 character names, 200 character titles and channels, 16 KB bodies, thumbnail validation and whole scores from 1 to 10.
* Check mobile Safari and Android browsers from 320 px through tablet and desktop widths, both themes, keyboard only, VoiceOver and TalkBack, 200% text and page zoom, forced colors, reduced motion, long unbroken content, focus visibility and no horizontal overflow. Complete a vote without swiping. Compare the stored outcome, totals and announcements on every client.
