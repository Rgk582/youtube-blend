# Blend for iPhone

Blend finds videos for friends sharing one phone, and the line they’ll remember is the one under each video that tells them why it fits the room.

## Design direction

Design for two distances. At arm’s length, each person needs to see what they’re agreeing to before handing back the phone. Across the room, everyone needs to see the picture and understand the pick. Use one leading edge, quiet lists, generous space around the current video and a tighter queue below it. Energy 2, rhythm 2, motion 1. iOS 18 and later, iPhone only.

**One signature element.** Give the reason the first line beneath the picture, ahead of the title, in warm New York italic. Repeat it at reading size beneath each upcoming title. It reads like a friend explaining a choice. Use the entire approved sentence even when it wraps. No quotation marks, badge, icon, separate label or colored names. The picture comes from the player alone.

## Tokens

Follow system appearance. Charcoal keeps the room dim while a film is playing, and amber makes the reason legible beside a bright picture without competing with the player’s red controls.

| Token | Dark | Light | Role | Dark on Room / Sheet | Light on Room / Sheet |
| --- | --- | --- | --- | --- | --- |
| Room | #111416 | #F6F5F1 | Page, plain list, control strip | surface | surface |
| Sheet | #202528 | #FFFFFF | Sheet, grouped form rows | surface | surface |
| Ink | #F7F5EF | #181B1D | Titles, body, controls | 16.96 / 14.20 | 15.86 / 17.31 |
| Quiet | #B9C1C4 | #525D61 | Status, supporting text, inactive labels | 10.12 / 8.47 | 6.22 / 6.78 |
| Amber | #FFD17A | #794600 | Reasons, primary action fill, action tint | 12.90 / 10.80 | 7.16 / 7.81 |
| Alert | #FF9893 | #AC222A | Errors, destructive actions | 8.95 / 7.49 | 6.38 / 6.96 |

Ratios to 1 use linearized sRGB, luminance weights 0.2126, 0.7152, 0.0722 and (lighter + 0.05) / (darker + 0.05). Room lettering on Amber measures 12.90:1 dark and 7.16:1 light. Use only these opaque pairs. Require 4.5:1 for normal text, 3:1 for large text (18 pt or bold) and meaningful nontext boundaries. Use Ink underlined links, Quiet for field outlines and visible disabled text, system separators only between already distinct rows. Keep text off imagery and translucent backgrounds. Increase Contrast promotes Quiet to Ink. Use native pressed, focused and destructive roles. Verify rendered states including system tint adjustments.

SF Pro makes the handoff and account states quick to scan. New York gives the group’s reason a different voice from the video publisher’s title.

| Use | SwiftUI style at Large, scaled by Dynamic Type |
| --- | --- |
| Home title | .largeTitle bold, 34 pt |
| Screen headings and current video title | .title2 bold, 22 pt |
| Current reason | .system(.title2, design: .serif).italic(), 22 pt |
| Upcoming reason | .system(.body, design: .serif).italic(), 17 pt |
| Names, sections, upcoming titles, buttons | .headline, 17 pt semibold |
| Fields, disclosures, instructions, links | .body, 17 pt |
| Status, channel credit, helper text | .subheadline, 15 pt |

* Use 16 pt horizontal insets inside safe areas except video. Allow 4 pt between related lines, 8 between controls, 12 row padding vertically, 16 between paragraphs, 24 between sections, 32 before first run copy. Use standard navigation and form geometry. Primary Button uses borderedProminent, large, 50 pt minimum height, roundedRectangle radius 12. Native form and sheet corners stay native. Video and plain rows have square edges. No custom glass, shadows or gradients.
* SF Symbols use matching text scale. gearshape is the only custom icon without text, labeled “Settings”. Use plus with “Add Person”, hand.thumbsup and hand.thumbsup.fill with “Thumbs Up” and “Liked”, forward.end.fill with “Skip”. Hide redundant symbols from accessibility. System supplies Back chevrons, disclosures and progress indicators.
* Keep every control and link at least 44 by 44 pt. Use safeAreaInset for bottom actions, never an overlay. At insufficient height or accessibility sizes move the action into the scroll content. Through .accessibility5, allow unlimited wrapping, stack name above state and buttons vertically, put the switch after its full label and move long navigation titles into the body as headings. Use ViewThatFits before collision. No text shrinking. Scroll focused fields above the keyboard. Honor Bold Text, Full Keyboard Access, visible focus, Return to submit valid input and Escape to cancel.
* VoiceOver follows reading order. Combine each person’s name and status, preserve button traits and give the native back control its destination. Read current reason with prefix “Why this pick”, then title and channel. Combine each upcoming row in title, channel, reason order. Keep player controls and captions accessible. Announce changed stages, errors and queue notices once, without moving focus away from playback. Move focus to the new heading on navigation and to “Play Next” when needed. Never speak a stale name. Use words for states and selected traits for feedback. Reduce Transparency uses opaque Room and Sheet behind app content and system adaptations for bars.

## Routes and notation

One NavigationStack starts at the group, titled “Blend”. Every saved ready person participates. There is no selection mode or tab bar.

* A person pushes “Person”. “Settings” pushes Settings. Back or edge swipe returns to the list. Rename opens a sheet. Forget returns to the list. Delete All Data returns to the empty group.
* “Add Person” presents one large sheet with its own NavigationStack. Name pushes consent. Back edits the name. Consent starts system authentication, then the same sheet shows fetching and completion. “Done” returns to the list. “Cancel” or swipe down discards uncommitted input. Reconnect and name authorization reuse the flow from Person and return there. Never stack app sheets.
* “Blend” pushes the build view. Success replaces it with “Now Playing”. Back cancels a build or ends playback and pops to the group. “Group” pauses playback and presents the same group stack in a large sheet with “Done” replacing the Blend action. Within it push add, rename and consent routes instead of nesting sheets. Done or swipe returns to the revalidated queue, paused. Resume in the player. Delete all from this paused sheet ends the session and returns to the empty root.
* External links use Link and return to the same step. Google owns all text and controls inside its system session. The embedded player owns its controls. Do not imitate either.

Frames show 375 pt portrait unless marked otherwise. Brackets mean actions, angle brackets indicate navigation, parentheses indicate system UI, and vertical spacing is schematic. Sam, Jo, Lee, Ana and sample video text are fixtures only. Braces in copy substitute live values. Use sentence case for messages and title case for titles and buttons.

## Group

Show who will influence the next queue and make the next handoff obvious.

~~~text
Blend                       (gear)

People
Sam                       Ready  >
Jo                        Ready  >
Lee                  Refreshing  >
Ana              Needs sign-in   >
[+ Add Person]

Only people marked Ready take part.
             [ Blend ]
~~~

Use a plain List of NavigationLinks in stable saved order, keyed by AccountRecord.id. Use displayName, falling back to “Unnamed Person” if empty. Repeated labels are valid. For collisions append a local ordinal to the name in the list, detail and confirmation only, for example “Sam (2)”, in saved order. Never use it for identity or explanations. No account photos, addresses or raw channel identifiers.

| State | Row | Person detail text |
| --- | --- | --- |
| ready with valid profile and current consent | Ready | “Blend can include you in this group.” |
| refreshDue | Refreshing with ProgressView while active | “Blend is updating your taste summary.” |
| temporarilyUnavailable | Temporarily unavailable | “Blend couldn’t update your taste summary. Try again when you’re online.” |
| needsSignIn | Needs sign-in | “Sign in with Google again to join the group.” |

Replay incomplete deletions before showing records. While waiting use ProgressView with “Opening Blend…” on Room. On launch, foreground and before building, run maintenance. Purge expired data before use. Refresh missing or older than 25 days with a valid token. A temporary failure can leave a valid summary ready. Expired data is never a fallback. Lost authorization immediately removes eligibility. Use members() as the participation source. For widened consent exclude the record and show “Needs sign-in” with “Blend has changed how it uses your data. Review the changes and sign in again.”

With at least two ready, enable Blend. Show the participation note only when someone is excluded. With fewer, replace the note with “One more person needs to be ready.” or “Two people need to be ready.” Disable Blend, promote Add Person and append one line per unavailable person in list order. Use “{name} needs to sign in.”, “{name} is still refreshing.” or “{name} is temporarily unavailable.” Omit these personal lines on the player. Never call the scorer below two.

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

Give this person control before Google opens. ScrollView with a leading VStack, full width Link rows and the primary action last in reading order. No preselected permission, scroll timer or consent inferred from sign-in alone.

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
> To remove your data, tap your name and choose Forget This Person. You can also remove Blend’s access in your Google Account.
>
> Stop screen mirroring before you sign in so others can’t see your account. Google may warn you that it hasn’t verified Blend.
>
> By tapping Agree and Continue, you agree to this use of your data and the YouTube Terms of Service.
>
> [YouTube Terms of Service](https://www.youtube.com/t/terms)
>
> [Google Privacy Policy](https://policies.google.com/privacy)
>
> [Blend Privacy Policy](https://rgk582.github.io/youtube-blend/privacy.html)

“Agree and Continue” stages the text version and date for this person. Commit only on successful identity verification and save. Cancel gives no new permission. Reuse this text on reconnect, showing “Your name is currently on for picks.” or “Your name is currently off for picks.” immediately before the removal paragraph when identity is retained. A wider use requires new explicit consent and a matching sign-in before any reuse.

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

For a duplicate channel, interrupt before writing with a native alert titled “Update {name}?” using the stored name. “This channel already belongs to {name} on this phone. Keep their name and settings and update their taste summary?” Actions “Update” and “Cancel”. Cancel discards the new grant and draft without revoking the shared grant. Update keeps the original record and preferences. The store needs a confirmation hook before committing add. Its current return value alone is too late. A later duplicate resolved by maintenance silently keeps the newer sign-in and removes the stale row without revoking access.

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
| Google cancelled | Sign-In Canceled | “You didn’t finish signing in.” | Try Again |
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
Remove Sam's sign-in, taste summary
and feedback from this iPhone and
ask Google to remove Blend's access?
       [ Forget This Person ]
       [ Cancel ]

       Delete All Data?
Remove everyone's sign-ins, taste
summaries and feedback from this
iPhone and ask Google to remove
Blend's access for everyone?
       [ Delete All Data ]
       [ Cancel ]
~~~

Use “Forget {name}?” and “Remove {name}’s sign-in, taste summary and feedback from this iPhone and ask Google to remove Blend’s access?” for one. For all use “Delete All Data?” and “Remove everyone’s sign-ins, taste summaries and feedback from this iPhone and ask Google to remove Blend’s access for everyone?” Append “This can’t be undone.” to both.

Keep the confirmation surface up until local deletion and queue reconciliation complete. Use a native sheet with the same buttons for both operations so the asynchronous commit can finish before dismissal. In an existing sheet push the confirmation step within its stack. Cancel dismisses only this step. Replace actions with “Removing data…” and ProgressView during the local commit. Block interactive dismissal and Back only during that commit. Remove affected feedback, names and future items before showing the group again. Do not wait for a successful network retry to acknowledge local removal.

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

            (progress)
       Finding recent videos...

~~~

Use a centered ProgressView and wrapping Text in ScrollView. Show “Updating taste summaries…” while maintaining accounts, “Finding recent videos…” while fetching uploads and metadata, then “Choosing videos for the group…” while ranking. Skip unused steps. No fabricated percentages or countdown. Back cancels the build and ignores late results. Revalidate membership before presenting a result.

~~~text
< Blend      Building the Blend

No Videos Found
Blend couldn't find any videos this
group can play here.

[ Try Again ]      [ Add Person ]
~~~

* needsMoreMembers returns to the group with the exact readiness copy and named recovery lines. No scoring.
* empty uses “No Videos Found” and “Blend couldn’t find any videos this group can play here.” Try Again starts maintenance and rebuilds. Add Person returns to the group and opens name entry. No automatic replay of the failed build.
* queue starts with the first item and includes all returned items, even a single one. Never show relaxation, candidate counts, scores or missing slots.
* Network and quota use the sign-in table’s heading and message. For quota use “Back to Group”. For network use “Try Again”. Server or other failure shows “Couldn’t Build the Blend” and “Blend couldn’t load videos from YouTube. Try again later.” Offer “Try Again” and “Back to Group”. On lost authorization rerun membership checks and rebuild for remaining eligible people or return to the group.

## Now Playing

Keep the official player stationary in portrait. Let someone read ahead or skip without covering the picture.

~~~text
< Blend      Now Playing      Group
+---------------------------------+
|                                 |
|        YouTube player           |
|          375 x 211              |
|                                 |
+---------------------------------+
Sam and Jo both enjoy astronomy
A Night at the Observatory
Night Sky
[ Thumbs Up ]              [ Skip ]

Up Next                  (YouTube)
How Telescopes Work
Night Sky
Matches this group's taste
~~~

Use a zero spacing VStack with fixed player first and a plain scrolling List below. First row holds current reason, title, channel, controls. Next Section holds noninteractive queue rows. No swipe actions, thumbnails, timestamps or row chevrons. Up Next header includes official source attribution. With no later item replace that section with “This is the last video.” Keep the source credit beside the current channel in that case. The current title and video.channelTitle use Ink and Quiet respectively. Never derive reasons from raw account data in a view.

### Landscape and mirroring

~~~text
667 x 375 pt, initial viewport
+-----------------------------------------------------------+
|                                                           |
|                Official player, 16:9                      |
|               No app controls over video                  |
|                                                           |
+-----------------------------------------------------------+
Below the fold in the same vertical scroll view
[ Back to Group ]         Now Playing               [ Group ]
[ Play Next ]                                  when blocked
Sam and Jo both enjoy astronomy
A Night at the Observatory
Night Sky                          [ Thumbs Up ]    [ Skip ]
Up Next                                           (YouTube)
How Telescopes Work
Night Sky
Matches this group's taste
~~~

In compact height use one vertical ScrollView and LazyVStack. Hide app bars. Place the complete player first, then an in-flow navigation row, controls and queue. “Back to Group” ends the session. “Group” opens the paused group sheet. Before rotation show “Turn your phone sideways for a full screen. Scroll down for the queue.” below portrait controls. On rotation keep the same player and item. Align video to the top unless a blocked start needs the fallback button. Use the enclosing scroll view’s native vertical pan to reach the list. Preserve all player gestures. Rotation to portrait always restores the visible navigation bar and controls. Provide VoiceOver custom action “Show Queue” on the player container to scroll to the navigation row without replacing web accessibility elements.

Size the embed to the full available video width. In portrait use the screen width and set height to width × 9/16, with no list insets (375 × 210.94 pt). In landscape use the largest 16:9 rectangle inside the unobstructed screen, width = min(available width, available height × 16/9), centered in a full width Room band. Wider displays need side margins to avoid cropping. Reserve no bar over video. At 667 × 375 the fit is 666.67 × 375 before safe area adjustments. Keep interactive content clear of cutouts and home indicator. Assert both dimensions at least 200 pt, target at least 480 × 270 landscape. If a transient layout cannot fit, pause and wait for valid geometry. Never compress the player to make room for text.

### Playback contract

Use one inline WKWebView player with native YouTube branding, controls, ads, links, captions and fullscreen behavior intact. No app overlay, mask, touch interceptor, sticky header, loading shade or floating transport over any pixel of the player. Hide the player surface before presenting account or confirmation UI. Pause before backgrounding, presenting sheets or leaving the screen. No audio alone, PiP, downloads or video cache. Allow AirPlay. Use the lowercase bundle origin https://com.rgk582.blend for baseURL and origin, strict-origin-when-cross-origin, playsinline=1, controls=1, enablejsapi=1 and rel=0. Swift owns advancement via load(videoID:), one video at a time.

| Event or action | Rendering and consequence |
| --- | --- |
| Initial load or ready | “Loading video…” below the player until playback or a user action is needed. Blend is the first explicit tap. Attempt autoplay only in foreground with more than half the player visible and no presented sheet. |
| playing or paused | Clear loading. Pause and resume through the player. Never automatically undo a deliberate pause. Pause if scrolled fully away. |
| ended | Revalidate, advance once, or show completion. Ignore duplicate events from an old item. |
| autoplayBlocked or insufficient visibility to start | Show “Tap Play Next to start this video.” with prominent “Play Next” immediately below video, before metadata. Scroll just enough to expose it, keeping more than half the player visible when possible. Tap returns to the picture and calls play() for the waiting item in the same user gesture, without advancing. At accessibility sizes scroll to the button even if it takes more than half the screen. This is a manual start. If still blocked show “Tap Play in the video.” |
| Skip | Record one session skip for the channel and advance as for ended. No negative feedback for player failures. |
| Thumbs Up | Give that channel a positive session signal once for this item. Change to filled “Liked”, selected and disabled. VoiceOver hint before voting is “Helps Blend choose videos for this group. Doesn’t like the video on YouTube.” |
| error 2, 5, 100, 101, 150 | Mark item unavailable, remove it and advance automatically. Show “Skipped a video that couldn’t play.” below the next player until the next transition. Coalesce consecutive skips. |
| error 153 | Stop. Show “Player Setup Error” and “Blend couldn’t identify this app to YouTube. Error 153.” with “Back to Group”. Never advance. |
| Other error | Stop on the item. “Video Couldn’t Play” and “Check your connection and try again.” Offer “Try Again” for this item and “Skip”. |

~~~text
< Blend       Now Playing     Group
|         Waiting player          |
Tap Play Next to start this video.
           [ Play Next ]
Matches this group's taste

< Blend       Now Playing
Queue Finished
You've reached the end of the queue.
          [ Back to Group ]
~~~

On exhaustion release the player. Use ScrollView with heading “Queue Finished”, “You’ve reached the end of the queue.” and “Back to Group”. If the last item failed add “Skipped a video that couldn’t play.” If none played because all failed, replace completion with “No Videos Could Play” and “YouTube couldn’t play any of these videos here.” Offer “Try Again” to rebuild and “Back to Group”.

### Live changes and reasons

Render QueueItem.explanation verbatim after validation by the queue owner. Use a channel or broad topic only. Example with verified permission is “Sam and Jo both enjoy {topic}”. If anyone has names off and the group has at most three members, use exactly “Matches this group's taste”. For larger groups with names off use only aggregate wording such as “{count} of you enjoy {topic}”. Never isolate a private person, mix names with anonymous counts or surface a singleton. Use the generic sentence when disclosure is uncertain. This required aggregate wording is the only audience count. No statistics, raw lists or statements that expose a specific like.

Observe PeopleStoring.changes, profile expiry, foregrounding and every advance. Invalidate affected reasons and cached scores immediately, including accessibility labels. Suppress stale rows while recomputing. Rebuild the remaining queue without removed, expired or unauthorized people, preserving the currently playing public video when eligible for playback. Update its reason or use the generic one. Replace the list atomically and announce “The group changed. Blend updated the queue.” For a name change alone rewrite reasons silently. Never show the outgoing name in a notice.

Below two, clear upcoming items and all personal reasons, skip scoring and let an already playing video finish. Show “Playback will stop after this video.” followed by the group’s one or two person requirement and “Back to Group”. Skip ends immediately. With no active video return directly to the group. Show named recovery lines only there. If the group still has two but rebuilding yields no candidates, show the empty build state after this video. Delete all clears every personalized field and all feedback immediately, even when the public video can finish.

## Settings

Explain the TV handoff, provide access controls and identify the video source.

~~~text
< Blend         Settings

Watch on a TV
Open Control Center, tap Screen
Mirroring, then choose your TV.
Turn the phone sideways.

Privacy and Terms
Blend Privacy Policy
YouTube Terms of Service
Google Privacy Policy

Remove Access at Google
Google Account Permissions

[ Delete All Data ]

Videos from (YouTube)
~~~

Use a scrolling Form with Section headings as shown. TV text continues with “Stop mirroring before passing the phone to someone to sign in.” Use the same three links as consent, in the order shown here. Under “Remove Access at Google” place “Open Google Account Permissions, choose Blend and remove its access. To delete your data from this phone, tap your name in Blend and choose Forget This Person.” Then the same permissions link as the deletion notices. Delete All Data opens the shared confirmation. Omit the action when no local people or feedback remain.

Use “Videos from” beside the official YouTube wordmark, accessibility label “Videos from YouTube”. Use the approved light or dark background variant at intrinsic proportions, at least 20 pt high, with prescribed clear space. Use this source attribution wherever app rows show YouTube content outside the player, including an unexpired channel title used as a fallback name. Group repeated credits once per visible content section. No decorative logo, altered player branding or YouTube in the app title or icon.

## Motion and critique

No orchestrated animation. Use system pushes, sheets, switch feedback and indeterminate ProgressView only. Respect Reduce Motion with immediate content replacement, no animated scroll or list moves and static progress text in place of motion when needed. Never animate private text out.

The first pass put the title first and the reason in a metadata footer. That would work for any video browser and would hide why these friends got this video. Moving the reason directly under the picture gives the group an answer before anyone reaches for Skip. I removed the proposed avatar strip. It repeated the roster and could put someone’s identity back on the TV after they turned names off.

## Implementation checks

Check both appearances at 375 pt and in compact height, Large and accessibility5, with VoiceOver, Bold Text, Reduce Motion and Reduce Transparency. Exercise long identical names, keyboard entry, canceled consent, duplicate and mismatched channels, expiry during a pick, deletion while offline, replay after interruption, blocked autoplay, all videos failing and error 153. Verify frame dimensions, actual rendered contrast, activation targets and mirrored playback on device. Device verification remains part of build acceptance.

## Open questions for Ryan

None. Names on picks start on for each new person, as the owner decided, because the consent text states it before sign-in. Turning a name off needs no sign-in, and turning it back on does (rule C3).
