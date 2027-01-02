# Changelog

What changed for people using ThockBox. The full list of pull requests is
on each [release](https://github.com/Bruno-Alumn/ThockBox/releases).

## 2.4.3

- Fixed the volume after an output device that wouldn't start works again:
  sound went back to the device you picked but kept the speakers' volume,
  which could be far too loud in headphones.

- Fixed ThockBox staying "Muted on speakers" after your headphones failed to
  start once. Turning sounds on, or waking the Mac, now tries them again.

- Fixed Play Anyway lasting into the next screen share when the first one
  ended while sounds were off.

- Fixed a muted place playing sounds again whenever macOS couldn't watch
  it, though ThockBox had already found your Mac there.

- Fixed sounds staying off after two Focuses in a row that turn them off,
  when you had turned them on during the first.

- Fixed settings exported during a Focus having the Focus's switch set in
  place of yours.

- Fixed the trackpad taps on sliders: each notch taps once, where some
  tapped twice on the way down and 70% and 90% could be missed.

- The Muted apps list is in order of name, and its remove button dims when
  there's nothing to remove. VoiceOver says when Reset Tone is done.

## 2.4.2

- Updates no longer accept a symbolic link disguised as the app in a disk
  image or zip, and bound disk image unpacking to the same size limit.
  Relaunching after an update or Accessibility grant also closes any open
  alert or file panel cleanly so two copies aren't left running.

- Head tracking now listens for AirPods connection changes so it picks up
  again when headphones reconnect, and Shortcuts and Focus filters load
  your switch sets when ThockBox wasn't running yet.

- Setting the Mac's clock back no longer delays the inactivity mute or wakes
  the timer repeatedly until the clock catches up. Saved and imported
  shortcuts also strip stray modifier bits before matching or checking for
  duplicates.

- An unknown location state clears any stale muted place, exporting a
  switch set refuses ancestor folders and case-mismatched paths inside the
  set, Option-clicking the menu bar icon can no longer swallow a later
  click's release, and login launches check Login Items directly.

## 2.4.1

- When a picked output device fails and ThockBox falls back to the Mac's
  default output, "Playing on speakers", per-device volume and spatial
  audio now follow the default too. Unplugging headphones with "Playing on
  speakers" on no longer starts audio on speakers first, and plugging them
  back in restarts once.

- Returning from a call or a sample-rate change now re-matches the device's
  format and retries if the output isn't ready yet, and multi-channel audio
  interfaces connect in stereo. Sound stall recovery also resets after
  waking from sleep or switching devices.

- Closing Settings stops watching audio devices until the window reopens,
  and screen-sharing checks pause while sounds are off or the screen is
  locked.

- VoiceOver now reads the menu bar status, Muting menus, release notes and
  unnamed places clearly, Tone's "Brighter" label fits under Bold Text, and
  Activity formats typing speed cleanly.

## 2.4.0

- ThockBox can be quiet while a keyboard that clicks by itself is
  connected, and play again once it's unplugged or out of reach. Pick it
  under Settings › Muting › Another keyboard is connected. ThockBox goes by
  what's connected: the Mac's own keys are quiet meanwhile too.

- "A different set each day" goes on through your sets again with a Focus
  that picks one and is on over midnight. Every day got the same set, the
  one after the Focus's. The Focus also keeps its set until it ends now.

- A set you pick during a Focus is also back after the next Focus, when
  one follows the other directly. It was the set from before both.

## 2.3.17

- ThockBox no longer keeps your Mac awake once the display is asleep. With
  sound going to Bluetooth headphones or a Bluetooth speaker it did, for as
  long as they were connected: it keeps the sound running there, so that
  the first key after a break is heard. Now it stops when the display goes
  to sleep, and is back when the display is.

- "Playing on speakers" mutes on a Studio Display too. Its speakers are
  connected by USB inside, and ThockBox took them for headphones.

## 2.3.16

- After the Mac's clock was set ahead by mistake and put right again,
  Activity leaves out the day that hasn't come yet. The keys typed
  meanwhile could make it your best day, and it counted in the daily
  average and the CSV.

## 2.3.15

- "Play Anyway" during a calendar event is over when the next event
  starts, also with no time between the two. ThockBox played through the
  second as well, and any after it that followed on.

- With the Mac's clock changed, muting during calendar events follows at
  once. It could take up to 15 minutes.

- While your calendars sync, ThockBox looks at them at most once a
  second. It looked at every change, and there can be many in a row.

## 2.3.14

- When ThockBox can't see your calendars or isn't allowed to show
  notifications, Settings has a button that opens the right page of System
  Settings, as it has for your location and following your head.

- "Couldn't find your location" isn't shown as you open Settings more than
  ten minutes after the search failed.

## 2.3.13

- Adding your current location goes on when you look at another page of
  Settings, and says so when you come back. It looked as if nothing was
  happening, and a second click could add the place twice. Turning off
  "Use your location" meanwhile now calls it off.

- "Couldn't find your location" goes away when Location Services is turned
  off, ThockBox isn't allowed to use your location, or Settings is closed.

- With Location Services turned off while ThockBox looks for your location,
  VoiceOver says that it's off, not that ThockBox isn't allowed.

## 2.3.12

- "Add Current Location" can't be clicked while Location Services is off
  for the whole Mac, and its help says why. A click said it a second time,
  and that message stayed after Location Services was turned on.

- Turning Location Services off and on makes ThockBox look up where your
  Mac is once, not twice.

## 2.3.11

- With Location Services off for the whole Mac as you turn on "Use your
  location", ThockBox asks to use your location once you turn it on. It
  never asked, and your places did nothing until ThockBox was reopened.
  Settings also stops saying it's off as you come back to its window.

- Back from allowing Motion access in System Settings, "Follow head
  movement" says at once if ThockBox has to be reopened. After half a
  minute without typing, it could wait for your next key.

## 2.3.10

- When you allow Motion access and choose Later as macOS offers to quit
  and reopen ThockBox, Settings says that following your head starts once
  it's reopened, with a button that does it.

- VoiceOver reads where to go in System Settings with a pause between the
  steps, in the messages shown in Settings.

- After places macOS couldn't watch are removed, the next one it can't
  watch is always tried again after a minute.

## 2.3.9

- "Follow head movement" says when ThockBox isn't allowed to follow your
  head, with a button to the right page of System Settings. It stayed on
  and did nothing. Once you've allowed it, ThockBox tries again when you
  come back to its window.

- A place macOS can't watch is left to its next try when you add, rename
  or remove another, and isn't tried again with Location Services off.
  Removing it no longer makes the next one that fails wait longer.

## 2.3.8

- When macOS can't watch one of your places, ThockBox tries again after
  a minute, then less and less often, down to once an hour. It tried
  every minute, and looked for where the Mac is each time, for as long
  as macOS refused. It also tries as soon as the Mac wakes.

- ThockBox no longer looks for where the Mac is in the moments a
  sleeping Mac wakes by itself, or goes on trying with Location Services
  off. It looks again when you wake the Mac.

- With "Follow head movement" on, unplugging your headphones no longer
  keeps the sound engine running a little longer when you aren't typing.

## 2.3.7

- Muting at your places settles where the Mac is more surely after a
  sleep. It looked once as the Mac woke, when Wi-Fi often isn't back
  and there's nothing to go by, and could then go on as at the place
  the Mac had left. It now looks again, up to four times in about
  three minutes, until it knows.

- "Follow head movement" starts as soon as you change to other
  headphones, also when you haven't typed for a while. It waited for
  the next key.

## 2.3.6

- "Follow head movement" rests when no key is heard: while sounds are
  muted, while the Mac sleeps, and 30 seconds after the last key. The
  headphones went on sending every movement of your head, and ThockBox
  went on reading them, for as long as sounds were on. The next key
  starts it again, with the way you face then as straight ahead.

- Waiting for Accessibility access, ThockBox looks for it every 2
  seconds for ten minutes, and every 30 after that. It looked every 2
  for as long as the Mac was on. Opening ThockBox, its menu or System
  Settings starts the ten minutes over.

## 2.3.5

- With "No typing for" set under Muting, ThockBox no longer wakes the
  Mac every 5 seconds to see whether the time is up. It looks once,
  when it would be, and then not again until you type.

- When the Mac wakes by itself for a moment during a sleep, ThockBox
  no longer checks on its sound engine, which is stopped then.

## 2.3.4

- The Tone sliders are heard as you move them, as the volume and the
  switch sets already were: a key for Brightness and Pitch, and a few
  for Variation. Until now you had to type to hear what they did.

- Brightness and Pitch are easy to put back in the middle, where
  nothing is changed: let go of close to it, they settle there. On
  macOS 26 and later they're also filled from the middle, so you see
  at a glance how far they are from it.

- Once its sound engine has paused, 30 seconds after the last key,
  ThockBox no longer wakes the Mac every 10 seconds to check on it.

## 2.3.3

- Two counts under Muting are written in your region's digits, like
  the numbers beside them: how many calendars count ("2 of 3") and how
  many apps are playing ("2 apps"). They were in Western digits
  wherever the Mac was set up.

- VoiceOver is given words where it was given abbreviations and
  symbols: the day and month in full when sounds are off until a later
  day ("Wednesday", "June 8") in the sidebar and under the switch in
  Settings, and for the best day on the Activity page; the keys by
  name in the line under the shortcuts and in the tip on a shortcut's
  Reset button, which had ⌃ ⌘ ⌥ and "Esc". What is shown is unchanged.

- When a set can't be added because of ThockBox's own folder, it says
  so in its own words, with where the folder is. It used to pass on
  the system's ("The file “Sounds” couldn’t be saved in the folder
  “ThockBox”…"), or a number in brackets. A full disk is called that.
  And a file that isn't a settings file at all is refused as "not a
  ThockBox settings file", like any other that isn't one.

- A recording with nothing in it to play isn't taken into a set. One
  that opens and says how long it is, with no sound after that (a copy
  that stopped part-way), was taken at its word: alone, it made a set
  that was added, selected, and silent on every key. It's left out
  like any file that isn't audio, and a set that lists it is refused
  by name.

- Two sets chosen or dropped together are no longer added as one. The
  pack.json of each was passed over and the recordings of both were
  given keys by their file names, under the first one's name; sets
  with their sounds in folders weren't added at all, with "No audio
  files found". ThockBox now says which is a set of its own, and to
  add it by itself. Folders of plain recordings still go together
  into one set, and everything in one set's folder, dropped together,
  is that set.

- A Mechvibes pack that cuts its keys from one recording no longer
  gives a key the whole recording when the key's timing is missing or
  can't be read: that key played every key in it. It's left to the
  pack's other sounds. One click for every key, cut shorter for some
  or not, is still a key's sound whole. And a key with a press and no
  release (null) keeps its press.

- A set kept somewhere else, with a link to it among your sets, is
  exported as the set. It was exported as the link, which leads
  nowhere on another Mac. And a set can't be exported into its own
  folder, where the copy went on into its own copy until the path was
  too long.

- A set's recordings can come to ten minutes in all, whichever way
  it's added. Each could be ten seconds and there could be five
  hundred, read whole when the set was chosen and at every launch
  (about 1.9 GB). And a pack.json or config.json of more than 4 MB
  isn't read: one of any size was, into memory.

- In a folder of recordings, a recording's name is cut to fit when
  it's longer here than on the disk it came from (a USB stick keeps
  accents in one piece that a Mac's disk writes apart). The set wasn't
  added, and the reason given was the disk's.

- Recordings with one name in two folders are both added when the name
  is as long as a file's name can be. The second is kept as "2-" and
  the name, which was then too long: the set wasn't added, and the
  reason given was the disk's. The name is cut to fit, and the
  recording still plays for the key its whole name says.

- A set is added when a link among your sets has the name its folder
  would get and leads to a folder that's gone (a set kept on a drive
  that's unplugged). It was refused, in the disk's words; the set gets
  the next name that's free.

- An update that starts installing while ThockBox is checking for one
  is left to finish. The check, when it came back, put "Version … is
  available" and its Install button over the download under way, and a
  click there started a second install beside the first.

- Mouse clicks and scrolling bring a stopped sound engine back, as a
  key does. If the engine had stopped though sounds were on (sound that
  wasn't ready after a wake, with nothing else to play through), only a
  key started it again: with the mouse alone in use, clicks and
  scrolling stayed silent until something was typed.

- A set exported from one Mac and added on another keeps its place in
  the settings brought with it. The second of two sets with one name is
  "…-2" behind the scenes, and arrived on the other Mac without the
  number: the apps given that set, or the set selected, went on playing
  another. It now keeps the id it had wherever that's free.

- A shortcut is shown under the key's name on the keyboard layout in use,
  from the moment the layout is changed.
  It kept the name it was recorded under: after a change of layout, or
  with settings brought from a Mac on another, Settings and the menu
  named a key that did nothing (⌃⌘Y from a Dvorak layout is ⌃⌘T on a
  U.S. one). The shortcut itself is the same keys as before. One on
  F13 to F20, Enter, Clear or Help that was set in 2.0.1 or earlier,
  and showed as ⌃ and an empty box ever since, has its name too; so
  has any other saved with nothing to see in its name, as "Key 110".
  The tip on a shortcut's Reset button names the keys it goes back to
  by the layout in use as well, where it could go on naming the ones
  of the layout before.

- VoiceOver says the key of a shortcut on an accent key: "Control
  Command Caron" for ⌃⌘ˇ on a Czech layout, and likewise ˆ, ˉ, and the
  apostrophe that is a letter on a Ukrainian one. It said the modifiers
  and no key. And it's told what a shortcut's Reset or Clear button
  did, with which other shortcut gave up those keys, if one had them:
  the button is gone once it's pressed, and nothing was said.

- A shortcut names its key so it can be told from the others. The
  number pad's keys are "Keypad 1" and so on, where ⌃ with the pad's 1
  and ⌃1 both showed as ⌃1. A Greek layout's ς and a Turkish one's ı
  keep their own letter, where each showed as the capital it shares
  with another key (Σ, I). A key that types a mark, like the vowel signs
  of a Thai or Devanagari layout, shows it on a dotted circle, where it
  sat on the ⌃ before it; so does one that types a letter that joins
  the same way (Thai's and Lao's "am"), and a mark that stands apart
  (three of a Myanmar layout's signs). And VoiceOver names the
  punctuation of other layouts (§ ´ ¨ ¡ ¥) as it does a comma.

- With **Scrolling** sounds on, every tick is the same soft tick, and
  typing after it sounds as it should. The first eight ticks after typing
  came out nearly three times as loud as the ones that followed, and the
  first eight keys after scrolling quieter than the rest, by about a
  third. Mouse clicks were a little off in the same way.

- A set with a trim of its own (`"gainDb"` in its pack.json) plays at
  that level from its first key. After a switch from another set, as
  when an app with a set of its own comes to the front, the first keys
  still played at the other set's level.

- A recording with damaged samples no longer spoils its set. A
  floating-point WAV can hold values that aren't sound at all ("not a
  number", or one far beyond full scale). One such sample made every key
  of the set silent, or was sent to the speakers with each press of its
  key. They are now played as silence, in sets of your own and in
  Mechvibes packs.

- Keystroke counts that no keyboard has reached, in settings written by
  hand or damaged, no longer crash ThockBox. Counted on from, or added
  up for the menu and the Activity page, they came to more than a number
  holds: it quit at the next key, or as the page opened. Each is now
  taken as the most a count can be.

- The Activity page names your best day wherever you are. Where the
  clocks go forward at midnight (Cairo, Beirut, Havana, Santiago), the
  day they do has no midnight, and the page showed that day as
  "2026-04-24", and never as "today".

- Sounds that come back while the Mac sleeps are started afresh when
  it wakes. A mute can end as the lid closes (the music stops, a call
  lets go of the microphone): the sound engine was started there and
  then, ran through the sleep, and was left as it was on waking, which
  could leave the first seconds of typing after it silent. The check
  for an engine that plays nothing had spent its three tries during the
  sleep as well, so one that stalled after the wake stayed silent until
  sounds were turned off and on. And turning them off and on, which is
  what's left if a wake is ever missed, works the first time when the
  output changed meanwhile: it took two. The engine that starts is
  looked after from then on as on a Mac that's awake: it's started
  again when the output changes or a key finds it stopped, and a start
  that fails is tried again. Each of those left it stopped until sounds
  were turned off and on once more. And a picked output that wouldn't
  start as the Mac went to sleep is tried afresh on waking: the tries
  made before were counted on, so the first one after the wake could
  send sound to the Mac's own output with the device there again. They
  are counted afresh as the Mac goes to sleep, when sounds are turned
  off or on, and when another output is picked, too: a try left
  waiting as sounds were turned off, or on again, was made once the
  engine was running, and started it over. And keys that find nothing
  to start ask less and less often, up to once a minute. They made six
  more tries as soon as the last six were over, some fifteen seconds
  each time, for as long as the output stayed away.

- With sounds for headphones only, a picked output that stops
  answering doesn't play on the speakers. Sound goes to the Mac's own
  output then, and that is the one asked whether it plays out loud,
  and whose volume is used. It was still the picked one: headphones
  that came back with a driver that didn't answer had keys playing on
  the speakers, unmuted.

- Sounds come back on the device there is. If the one ThockBox was
  playing through left while sounds were off or muted (headphones put
  back in their case) and the sound engine then failed to start on it,
  it wasn't pointed anywhere else: keys could stay silent until a
  device was plugged in or taken out.

- An export of a set that can't be finished leaves nothing behind. If
  the disk filled or was taken out part-way, the folder stayed with
  the part that had been copied: it looked like the set and, added on
  another Mac, was taken for a folder of loose recordings.

- Settings exported over an earlier export replace it once they're
  whole. The earlier file was emptied first, so a disk that filled up
  part-way left neither the old settings nor the new.

- A named pipe with a recording's name no longer leaves ThockBox waiting
  for good. Opening one waits for something to write to it, so **Add Your
  Own** on a folder that held one never finished, and a set among yours
  that listed one stopped the app as it was chosen or at launch. Anything
  that isn't a file is now passed over like a recording that can't be
  read.

- A set with a very long name can be added. A set's folder is named
  after it, and a name longer than a folder's can be (some 250 letters
  in a pack.json or a Mechvibes pack, or a folder of your own named in
  84 Chinese or Japanese characters) was refused with an error about
  the file name. The set keeps its whole name.

- A set is listed whatever letters its name has. A few letters, in
  Malayalam for one, join the character after them into one. Followed
  by a "/" in a set's name, such a letter took the "/" into the name of
  the set's folder: the set went into a folder inside another, and never
  appeared in the list.

- Only a licence comes along with a set. Adding a set took any file
  named LICENSE with it, whatever its size, and exporting the set passed
  it on: a disk image called LICENSE.dmg, say. One larger than 1 MB is
  now left where it is, and a licence comes as its text alone, without
  anything else the file carries (a resource fork). A licence that
  can't be read no longer keeps the set from being added: the set comes
  without it.

- A recording comes into a set as its sound, and no more of it than
  sound can be. Each was copied with whatever was attached to the file
  (a resource fork, notes kept on it), and whatever its size: a file
  that plays for half a second can hold anything else besides. What's
  attached now stays behind, and a file over 64 MB (ten seconds at
  192 kHz, 32 bits and eight channels come to 61 MB) is left out of a
  folder of recordings; a set that lists one isn't added.

- A Mechvibes pack's recordings are read once each, and up to about ten
  minutes of them in all. Each was read whole whatever its length (ten
  minutes took 254 MB, with ThockBox stopped while it was read), and
  once more for every way the pack's config.json spelled its name. A
  recording that takes a pack past ten minutes is passed over, like one
  that's missing, and it's the same one each time: which were read
  first changed from one launch to the next. A pack whose keys come to
  more than ten minutes of sound once cut apart isn't added.

- With **Increase Contrast** on in System Settings › Accessibility ›
  Display, the menu bar icon is drawn solid while sounds are off or
  muted. Dimmed, as it is otherwise, it was hard to find at all.

- With **Reduce Motion** on, the app icon in the Welcome window dims
  when pressed and no longer sinks.

- Escape closes What's New, and so does Command-period, and Escape
  closes the alert shown when macOS won't let ThockBox open at login.
  No key closed that alert before: only a click on OK did.
  Command-period is the same key with Caps Lock on, on every keyboard
  layout.

- While a shortcut is recorded, the Keys page says that Esc cancels.
  VoiceOver is told so too, and what each key came to: recorded,
  cancelled, or refused, with what would work. A key that was refused
  used to get a beep and nothing else, and one held down a beep for
  every moment it was held: now one.

- VoiceOver says how **Check Now** and **Add Current Location** came
  out: up to date or not, the place added by name, or what went wrong.
  The answer used to appear beside the button and go unspoken. Check Now
  also stays where it is during the check; it used to give way to a
  spinner, and VoiceOver and the keyboard lost their place on the page.
  Pressed while ThockBox is making a check of its own, it waits for
  that one and says how it came out, and shows why if it failed. A
  check that fails leaves an update already found where it is, ready
  to install.

- The volume slider in the menu plays a sample when VoiceOver moves it,
  a moment after the last step, so the new level can be heard. Only
  letting go of it with the mouse did.

- With **Increase Contrast** on, the bars of the Activity charts are a
  darker coral in the light appearance, where the usual coral is hard
  to make out against white.

- With the day's count or the typing speed beside the menu bar icon,
  VoiceOver still says whose icon it is and whether sounds are on:
  "ThockBox, sounds on, about 1,200 keystrokes today". It read the
  text alone, "1.2K". As much of the count is said as is shown, however
  the region writes it: with India's, 123,456 is "1.2L" and "about
  1,20,000".

## 2.3.2

- Switching to another app costs ThockBox far less. Each switch made macOS
  draw the menu bar icon again, several times over, though nothing about
  it had changed: about 10 ms of work at every switch, measured on
  macOS 27. The icon is now drawn again only when it changes, and a switch
  takes a fifth of that.

## 2.3.1

- Under **Other apps playing sound**, a web page's sound counts as the
  browser's. Playing now listed the hidden process that plays it,
  "com.apple.WebKit.GPU" for Safari and other browsers built like it,
  and the menu said "Muted while com.apple.WebKit.GPU plays". An app's
  helpers now go by the app's name, and one you had unchecked stays
  unchecked as its app.

- The volume slider in the menu runs across the whole menu, with the
  same space at both ends. In a menu wider than the slider, which on
  macOS 26 and later is every time, it stopped short on the right.

## 2.3.0

- ThockBox can install its updates by itself. Turn on **Install updates
  automatically** in Settings › General, and a new version goes in once
  nobody has used the Mac for five minutes. No window opens; the menu
  then has a What's New line that says what changed. It's off until you
  turn it on, and an update waits in the menu for a click, as before.
  Either way ThockBox only installs a download that is signed with its
  Developer ID and notarized by Apple.

- When ThockBox's sound couldn't be started again, say with Bluetooth
  headphones that weren't ready as the Mac woke, it stayed silent until
  sounds were turned off and on. The next key press now starts it again.

- With an output device picked under Play through, sounds come back
  twice as fast after a mute ends or sounds are turned on. ThockBox
  restarted its audio engine twice each time.

- With the Graphite app icon, ThockBox uses about 7 MB less memory.

## 2.2.0

- ThockBox now runs on Intel Macs as well as Apple Silicon. Downloads up
  to 2.1.0 held only the Apple Silicon build, which an Intel Mac refuses
  to open.

- On macOS 26 and later, ThockBox's icon in the Dock and in its own
  windows is the Liquid Glass one. Every launch replaced it with the flat
  icon made for older versions of macOS. The Graphite icon is made from
  the Liquid Glass one, too.

- ThockBox uses about 8 MB less memory.

- Picking an output device whose driver has stopped responding no longer
  freezes ThockBox. It hung as soon as the device was picked and then at
  every launch, since the pick was saved; seen with a virtual audio
  device. ThockBox now plays through the system output until the device
  responds, and says so under Play through in Settings › Sound.

## 2.1.0

**Starting up and windows**

- With the menu bar icon hidden, opening ThockBox shows Settings the
  first time. It used to start with nothing to see, and only a second
  open brought Settings up. Importing settings that hide the icon brings
  Settings back after the restart, too.

- Opening a second copy of ThockBox while one is running, like the one
  inside a newly downloaded disk image, brings up the running one's
  Settings instead of starting beside it. Two copies meant two menu bar
  icons and every key sounding twice.

- Clicking ThockBox in the Dock while the Welcome or What's New window
  is open brings that window forward. Settings used to open on top of it.

- After an update that needs Accessibility access again, Settings opens
  before macOS asks, so the prompt is no longer hidden behind the window.

- Closing What's New or the Welcome window while Settings is minimized
  keeps ThockBox in the Dock, so Settings can be brought back. Closing
  Settings from its Dock tile while it is minimized no longer leaves
  ThockBox in the Dock.

- When macOS refuses "Open at login", ThockBox says why and offers to
  open Login Items settings, instead of the switch quietly flipping back.

**Keys and sound**

- Handling a key press takes about a fifth less of ThockBox's main
  thread. Playing the sound, which is most of a key's work, costs what
  it did.

- Turning sounds off and on again with a key still held no longer plays
  a lone release click when that key comes up. ⌥-clicking the menu bar
  icon twice did it every time, as ⌥ was let go.

- Tab or Return into a password field no longer leaves a lone release
  click the next time that key comes up.

- With the icon set to turn sounds on or off and mouse click sounds on,
  clicking the icon to turn sounds on no longer plays a lone release
  click.

- A key no longer goes silent now and then because one of its recordings
  is missing, or always because its list of press sounds is empty. It
  plays one of its others, or the set's default sounds.

- F13 to F20 play the top row's sound from the right, like the other
  function keys. They played the set's default sound from the middle.

- Picking a set while the app in front has a set of its own plays a
  sample of the set you picked.

- The Try it field, set samples and status line in ThockBox's windows
  are no longer silenced because the app you opened them from is on the
  muted list or outside "only in chosen apps". Back in that app it is
  muted as before.

**Turn Off For and Focus**

- Turn Off For comes back at the time it shows, also after the clock is
  set back or ahead, the time zone changes, or the Mac sleeps. With the
  clock set back, sounds stayed off until you opened the menu.

- "Sounds off until" says the day when it isn't today: "Sounds off until
  Wed 8:00 AM".

- A Focus that turns sounds off now holds a Turn Off For that was still
  running. Sounds used to come back in the middle of the Focus when the
  time was up, and then go off for good when the Focus ended. When the
  Focus ends, the Turn Off For carries on to its own time, or sounds
  come back if that time has passed.

- A Turn Off For started during a Focus that turns sounds off no longer
  brings sounds back in the middle of the Focus, and runs to its own
  time if the Focus ends first. Started from Shortcuts or AppleScript,
  it used to turn sounds on when its time was up and leave them off for
  good at the end of the Focus if they had been off when it began.

- Sounds you turn on during a Focus that turns them off stay on when it
  ends. They used to go off again if they were off, or off for a while,
  before the Focus began.

- A Focus that turns sounds off no longer changes your switch set back
  when it ends. A set you picked during the Focus stays, and with a
  different set each day, a Focus that runs through the night no longer
  puts yesterday's set back each morning. A set you pick by hand during
  a Focus that chose one stays, too.

- Sounds you turned off by hand during a Focus that only picks a switch
  set stay off after a second Focus that turns sounds off. They used to
  come back on.

- "Turn ThockBox Sounds Off" in Shortcuts and `set sounds enabled to
  false` in AppleScript keep sounds off while a Turn Off For is running,
  or one a Focus is holding. Its timer used to turn them back on.

**Muting**

- Muting while other apps play sound now notices sound that starts in an
  app that already had its audio open, like pressing Play in a paused
  music player. It used to see only apps opening or closing their audio.

- With muting during calls or while other apps play sound on, ThockBox no
  longer does a little more work each time another app starts or stops a
  sound.

- Command-line players such as afplay are listed by name under Playing
  now, instead of as a blank row.

- A calendar event that was canceled and is still in your calendar no
  longer mutes.

- Quiet hours begin and end once on the night the clocks go back,
  instead of muting or playing again in the repeated hour.

- The quiet hours times in Settings are right on the days the clocks
  change. They used to show an hour late in spring and an hour early in
  autumn, while quiet hours still ran at the times you set.

- Removing a saved place asks first, since adding it again means going
  back there. Add Current Location is dimmed while ThockBox isn't
  allowed to use your location, and says when Location Services is off
  for the Mac; a click used to do nothing, or say to check that Wi-Fi is
  on.

- Removing a place while its name is being edited can no longer rename
  the place below it or quit ThockBox.

- A "No typing for" timeout set outside Settings to a value the menu
  doesn't offer shows as the nearest one instead of a blank menu.

**Shortcuts**

- The next-set and volume shortcuts work when the on/off shortcut is one
  kept from an old version, like ⌥K. They could be recorded but did
  nothing.

- Shortcuts are shown with the key as your keyboard layout labels it:
  ⌃⌘T on Dvorak for the standard shortcut, and ⌃⇧1 rather than ⌃⇧! when
  Shift is part of it. F13 to F20, Enter, Clear and Help show their
  names instead of an empty box.

- On keyboard layouts other than US (Dvorak, Russian, Greek and others),
  the keys of the on/off shortcut can no longer be recorded for a second
  shortcut, which then never worked.

- Closing a ThockBox window while recording a shortcut ends the
  recording, so the on/off shortcut isn't left switched off.

- The volume-down shortcut no longer turns the volume up when it was set
  below 5%.

**Switch sets**

- A different set each day keeps the day's set when the date goes back,
  as it does flying west over midnight. It used to change on landing and
  again at midnight.

- Adding your own recordings takes only files that can play as a key. The
  hidden copies a USB stick keeps beside each file, empty or damaged
  files, and recordings over 10 seconds are left out; they used to become
  keys that stayed silent, or that started a whole recording.

- Adding a set from a folder with a pack.json takes only the sounds that
  set lists. It used to copy everything in the folder, so a pack.json
  dropped from Downloads brought all of Downloads with it. A set that
  lists a recording over 10 seconds is refused with the reason.

- A switch set takes up to 500 recordings. A folder of thousands of
  audio files, or a Mechvibes pack defining thousands of sounds, is
  refused with how many there are; it used to be added whole and read
  again at every launch.

- Adding a set whose pack.json can't be read says what's wrong with it,
  such as `"gainDb" should be a number`.

- A set's `"gainDb"` is kept between −24 and +12 dB. A pack.json that
  said 40 played every key at full scale wherever the volume slider was,
  and −200 was a set that made no sound.

- A set already among yours that lists a very long recording no longer
  slows down every launch or takes hundreds of megabytes: only the first
  10 seconds are read. A file whose length was too large to count quit
  ThockBox each time it started.

- Recordings with more than two channels, from a four-track recorder or
  a surround export, now play. They used to be added like any other set
  and then stay silent.

- A set recorded with its sound on one side only is loudness-matched
  like the others. It used to play as loud as it was recorded.

- Adding sets copes with more: two files whose names differ only in
  capitals, recordings that are links to files kept elsewhere, a set
  with no name (it takes its folder's), and a set whose ID a folder you
  placed among the sets by hand already used.

- A copy of a bundled set's folder placed among your sets by hand is no
  longer a second row under the bundled set's ID. Removing that row used
  to take every app's choice of the bundled set with it.

- Mechvibes packs import more dependably. Timings outside the recording
  are kept in range, a key left empty is skipped, and no key is given a
  recording over 10 seconds. A pack with wild timings or a damaged sound
  file used to quit ThockBox.

- Exporting a set whose name has a "/" or starts with a dot offers a
  name a folder can have. "Cream/Lubed" used to ask for a folder inside
  another.

- Exporting a set over a folder that's already there moves that folder
  to the Trash. It used to be deleted for good, along with anything else
  in it.

- A switch set named "Volume" no longer puts the menu's volume slider
  and "Today:" line into the Switch set list in Settings.

**Activity**

- The day's keystroke count is kept when the date goes back to a day
  that was already counted, as it does flying west over midnight. That
  day used to start again at zero and lose what it had, and typing speed
  could then show hundreds of words a minute.

- Keystroke counts are saved within ten seconds of typing. A crash, a
  force quit or a power cut used to lose up to 99 of them, and the
  all-time count could fall behind by a few dozen after a force quit
  just after midnight.

- Activity's best day, daily average and CSV no longer show days from
  more than 30 days back on your first day back after a break.

- Setting the clock more than 30 days ahead and back no longer empties
  the Activity history.

- Typing costs less after Settings was closed on its Activity page. The
  page went on redrawing both of its charts twice a second with nobody
  to see them, which also held about 10 MB.

- Today by Hour gives every hour its own name on the day the clocks go
  forward.

- Numbers in the menu bar and the menu's Today line are written in one
  set of digits where the region doesn't use 0 to 9.

**Settings**

- Importing settings now makes this Mac like the other one, says so
  before it starts, and tells you to quit and reopen ThockBox if the
  restart doesn't happen. A setting nobody had changed on the other Mac
  isn't in the file, and used to stay as it was here: quiet hours, apps
  that play no sound, app sets and shortcuts carried on under settings
  said to replace them.

- Importing settings that use switch sets you added on the other Mac
  names the ones this Mac doesn't have and says how to bring them over,
  before anything changes. Another set used to play in their place with
  no reason given.

- Importing settings brings the volume across. The current output
  device's own volume used to replace it at the next launch. A shortcut
  in the file that repeats another action's keys is left out.

- A settings file with a value that isn't a number is no longer a reason
  for ThockBox to quit at every launch.

- "Notify when the switch set changes" asks for permission when ThockBox
  starts with it already on, as it is after importing settings, and
  Settings › General says when notifications are turned off for ThockBox
  in System Settings. The switch used to stay on with nothing ever
  showing.

- Settings looks again when you come back to its window. After allowing
  Calendars in System Settings, it no longer goes on saying ThockBox
  can't see your calendars until you switch pages.

- Dragging the volume or tone sliders in Settings does less work: the
  output's delay is no longer asked for on every step.

- "Dim the icon while sounds are off or muted" and "Graphite while
  sounds are off or muted" now say what they do.

- Dates and short numbers are in English on a Mac set to another
  language, in that region's formats, like the rest of ThockBox's text.

**The menu**

- The menu's volume slider plays its sample once. A second one used to
  play as the menu closed.

- The View, File and other menus at the top of the screen can no longer
  end up grayed out while a ThockBox window is open.

**VoiceOver**

- VoiceOver reads the menu's Today line as words, the menu's volume as a
  percentage, the shortcut under Play keyboard sounds and the Modifier
  keys switch as key names, and each bar in Today by Hour as a time of
  day.

- VoiceOver reads a shortcut on a punctuation key by name, "Control
  Command Comma" for ⌃⌘, instead of leaving the key out.

**What's New**

- What's New no longer runs a group's title into the note above it.
  Updating from a version before 1.1.0 showed notes such as "Each output
  device remembers its own volume. **Muting**".

**Updates**

- Updates are checked more strictly. A download far too large to be
  ThockBox is given up on, one that would unpack to far more than
  ThockBox's size is refused before it's copied, and a copy notarized by
  Apple only installs an update that is notarized too.

- An update signed with a renewed Developer ID certificate keeps the
  Accessibility permission instead of asking for it again.

- An update whose download fails says so, and to check your connection,
  instead of "The update couldn't be installed."

- A background update check that can't reach GitHub no longer hides an
  update found earlier. "Update to …" used to drop out of the menu until
  a later check got through, as it did when the Mac woke before it was
  online.

- The daily update check carries on after the clock is set back. A check
  made while the date was ahead used to put off every later one until
  that date came.

- ThockBox opened straight from its disk image says to move it to
  Applications when you try to update. It used to say "The update
  couldn't be installed." however often you tried.

- Updating a copy that was moved or renamed while it was running asks
  you to reopen it first. The new version used to land where the app had
  been, and the copy you moved stayed as old as it was.

- Quitting ThockBox while an update is installing no longer leaves the
  update's disk image mounted.

**Shortcuts app and AppleScript**

- AppleScript: `set off until to missing value` turns sounds back on, as
  the dictionary says. macOS used to refuse it with "Can't make missing
  value into type date".

- AppleScript: setting `sound pack` to a name no switch set has is now
  an error for the script, instead of doing nothing, and a set's ID wins
  over another set's name.

- A script that sets the volume to something that isn't a number no
  longer makes ThockBox quit when Settings › Sound opens.

- Shortcuts: the Turn Off action's summary reads "for 1 min", no longer
  "for 1 minutes".

**Privacy prompts**

- The Location prompt says what Settings already did: adding a place asks
  Apple for its address, to name it, and ThockBox checks where your Mac
  is when it starts.

## 2.0.1

- ThockBox no longer freezes when headphones connect while it's running.
  With spatial audio on, connecting AirPods could lock the app for over a
  minute and then for 5 seconds on every key.

## 2.0.0

- ThockBox is now signed with an Apple Developer ID and notarized by
  Apple, both the app and the disk image it comes in. macOS opens it
  like any other trusted app: no "Open Anyway" in Privacy & Security,
  on your Mac or on one you install it on for someone else.

- Updates from 1.11.4 or later install by themselves and keep your
  Accessibility permission. From 1.11.3 or earlier, download this
  version once by hand.

## 1.11.6

- Places are more dependable. ThockBox checks where your Mac is when it
  starts and each time it wakes, so it knows you've moved even if macOS
  didn't report the arrival. Adding a place keeps trying for up to 20
  seconds; it used to give up at the first failed attempt, which is
  common on a Mac.

- A vague location reading no longer flips a place to "not here" while
  you're still there, and Add Current Location waits for you to answer the
  Location prompt before its 20 seconds start.

- Shortcuts: starting to record a second shortcut ends the first recording
  (it used to keep swallowing key presses), and resetting the on/off
  shortcut clears another shortcut that had taken its keys.

- Play Anyway while music plays now holds when a second app makes a sound.

- "Paused by" a password field clears from the menu bar icon and Settings
  as soon as you type again.

- Tab now sounds in ⌘Tab, and so do other keys macOS takes for itself
  (Esc in the app switcher, Space in ⌘Space). ThockBox used to hear only
  the keys that reached an app.

- Spatial audio is now always rendered for headphones, rather than left
  to macOS to guess from the output device.

- A key release only sounds if its press did: no lone click after a
  password field or when a mute lifts while a key is held.

- Play Anyway works when two things mute at once (a call during a calendar
  event); it used to swap between the two.

- Calendar access switched on or off in System Settings is picked up
  without restarting ThockBox.

- A different set each day, and a Focus that picks a set, change it
  silently; they used to play a sample click with nobody typing.

- Scrolling sounds play in ThockBox's own windows, and an app whose set
  was removed shows the set it now plays.

- With Spatial audio on while sound goes to speakers, Settings now says
  that keys play in stereo until headphones are connected.

- The menu's volume slider keeps its blue fill every time the menu opens;
  it used to turn gray from the second opening on.

## 1.11.5

- ThockBox is now signed with Apple's Developer ID and notarized by Apple,
  so a download opens with one click instead of a trip to System Settings.
  Updating from an earlier version asks once more for Accessibility access;
  ThockBox opens Settings to help. If you're on 1.11.3 or earlier, download
  this version from the website once; later updates install themselves.

- Muting by place works again. Turning on Use your location asks for
  Location access right away, the places list shows its Add Current Location
  button again (it was cut off, so there was no way to add a place), and
  each place has its own remove button. If Location Services is off or
  ThockBox isn't allowed, Settings says so and opens the right page.

## 1.11.4

- Groundwork for releases signed with Apple's Developer ID and notarized by
  Apple, so later downloads open without the "Open Anyway" step in System
  Settings. When that update arrives, ThockBox may ask once more for
  Accessibility access, and opens Settings to help you grant it.

## 1.11.3

- ThockBox opens again after importing settings or installing an update.
  It used to quit and stay closed until you opened it yourself.

- With sounds off, Turn Off For and Switch Set are grayed out in the menu,
  rather than opening lists of choices you can't pick.

- Recording a shortcut that another ThockBox shortcut already uses now
  says so, instead of asking for different modifier keys. The message also
  goes away once a shortcut is recorded or recording is cancelled.

- Activity's Today by Hour chart centers each hour label under its bar.
  The labels used to start at the bar, so 6 AM's typing looked like 5 AM's.

## 1.11.2

- Places keep working after ThockBox restarts (it used to wait until you
  crossed a place's edge), a place that macOS can't check is tried again,
  and adding a place gives up with a message instead of spinning forever.

- Fixes from a code review: Return in the welcome window's Try it field no
  longer opens System Settings, the welcome window no longer hides behind
  other apps when opened from Settings, menu bar apps you type into (like
  Raycast) count as the app you're in again, and renaming a place keeps
  Play Anyway.

- **Simpler Settings:** shorter notes, shown only for the options you've
  turned on, sets for specific apps at the bottom of the Sound page, and
  menu bar options shown only while the menu bar icon is.

- What's New marks every fix with the wrench icon, including the bold
  "Fixed on macOS 27" note.

- The update preview in Settings › General lists the changes in plain
  words, the same as What's New, instead of pull request titles.

## 1.11.1

- The Welcome and What's New windows open fully on screen instead of
  running under the Dock on shorter displays.

- More polish: failed exports and imports explain what went wrong (a
  failed daily counts export used to say nothing), buttons line up on the
  right as in System Settings, the Places list keeps names aligned and tells
  VoiceOver where you are, and clearer wording in a few places.

- Settings › General shows a green check mark when Accessibility access is
  allowed, like the Welcome window.

- The menu's volume slider no longer stays gray after sounds are turned
  off and back on.

## 1.11.0

- **Mute by place:** save places like the office or a library, and ThockBox
  stays quiet there, or plays only there. macOS watches the places and tells
  ThockBox only when you arrive or leave, so it uses no extra battery, and
  it asks for Location access only when you add a place. It works with the
  other mutes: a meeting still mutes, and Play Anyway plays through.

- **Fixed on macOS 27:** the volume slider and today's typing count are
  back in the menu bar menu.

- The Settings window's title shows the page you're on instead of
  "Untitled".

- Fixes from testing on macOS 27: the menu no longer offers to mute a
  system prompt (like "Mute in CoreLocationAgent") after one appears,
  Settings footers show in full instead of ending in "…", the Tone sliders
  line up, the sidebar shows ThockBox's whole status, and on first launch
  macOS's Accessibility prompt opens in front of the welcome window
  instead of hidden behind it. Shortcuts line up in one column, with a
  small clear button beside a set one, and Settings › General groups the
  menu bar options under their own heading.

- Polish across Settings, the menu and the welcome windows: clearer
  wording, shortcut buttons that line up, an icon for every listed app,
  Turn Off For dimmed rather than hidden while sounds are off, and better
  VoiceOver labels.

## 1.10.0

- **A Liquid Glass app icon** on macOS 26: the keycaps and sound waves
  redrawn as layers that pick up the system's glass, tinted and clear
  styles. macOS 13 to 15 keep the current icon.

- The Welcome and What's New windows match the new Settings window:
  colored icons beside each setting and each note, and a centered header.

- **A new Settings window**, laid out like System Settings: a sidebar of
  pages with colored icons and ThockBox's status at the top, in a wider,
  shorter window you can resize.

- **Get ThockBox Typing Stats** in Shortcuts: keystrokes today or in total,
  today's typing speed, or days in a row, for automations and widgets.

## 1.9.0

- **Today in the menu:** the menu bar menu shows today's keystrokes and
  typing speed under the status line.
- **Keys typed by other apps** (text expanders, password managers, remote
  control) can be left silent and uncounted: Settings › Keys.
- **Reset Accessibility access** from Settings › General › Help, for when
  ThockBox is switched on in System Settings but still can't hear keys.

## 1.8.1

- Fixed: Play Anyway no longer switches off other mutes (going idle still
  mutes), and a sleep doesn't carry it into the next night.
- Fixed: quiet hours follow time zone and clock changes, and the streak
  counts yesterday right after waking past midnight.
- Fixed: imported settings only bring shortcuts that meet the usual rule, and
  importing a set each day keeps the imported set for today.
- The menu's Turn Off For › Until Tomorrow Morning is now Until 8 AM.

## 1.8.0

- **Today by hour** in Settings › Activity: a chart of when you typed today.
- **Key releases** can be turned off (Settings › Keys) for just the press
  sound.

## 1.7.0

- **Play only in chosen apps** (Settings › Muting): turn the app list around
  so ThockBox plays only in those apps and stays quiet everywhere else.
- **Play Anyway** in the menu while ThockBox has muted itself: sounds play
  until that reason ends, and the next time it comes up it mutes again.

## 1.6.0

- **Volume up and down shortcuts** (Settings › Keys, none by default): 10%
  steps from anywhere.
- **Streak** in Settings › Activity: how many days in a row you've typed.

## 1.5.0

- **Turn Off For** in the menu: 15 minutes, 1 hour, 4 hours or until 8 am,
  instead of only an hour.
- **Quiet hours** (Settings › Muting): mute every day between two times,
  10 pm to 8 am unless you pick others.
- **Export and import settings** (Settings › General › Help): bring your
  setup to another Mac. Keystroke counts and things tied to this Mac
  (output devices, calendars) stay put.
- **A different set each day** (Settings › Sound, off by default): moves to
  the next switch set each new day.
- **Best day and daily average** in Settings › Activity, over the last 30
  days.

## 1.4.0

- **Typing speed in the menu bar** (Settings › General): today's words per
  minute beside the icon, alone or after the keystroke count.
- **A shortcut for the next switch set** (Settings › Keys, none by default),
  and a Next ThockBox Switch Set action in Shortcuts.

## 1.3.0

- **Typing speed** in Settings › Activity: today's words per minute, at five
  keystrokes a word, leaving out pauses.
- **Sets for specific apps** (Settings › Sound): give an app its own switch
  set, say a quieter one in Terminal. It plays while that app is in front;
  every other app plays your usual set.

## 1.2.4

- Fixed: head tracking now starts when AirPods connect after spatial audio
  is on, and faces ahead again when they disconnect.
- Fixed: an app whose name can't be read can be unchecked under Playing now.

## 1.2.3

- The menu names the app when one app's sound mutes ThockBox ("Muted while
  Spotify plays"), so you know what to uncheck under Playing now.
- **What's New covers skipped versions:** updating from 1.2.0 straight to a
  later version shows what every version in between added.

## 1.2.2

- **Spatial audio follows your head** with AirPods (Settings › Sound › Follow
  head movement): the keys stay in place when you turn your head. Needs
  macOS 14.

## 1.2.1

- **See and ignore what counts as playing sound.** With Mute while other apps
  play sound on, Settings › Muting lists the apps holding sound open now; uncheck
  one (a call app, a browser) to stop it muting ThockBox.
- Fixed: the "Hey Siri" listener counted as an app playing sound, so that
  mute could stay on with nothing playing.

## 1.2.0

- **Mute during calendar events,** from the calendars you choose. All-day,
  free and declined events don't count. ThockBox asks for Calendars access
  the first time.
- **Mute while sharing or recording the screen,** so a call's screen share
  doesn't carry your typing.
- **Mute while other apps play sound,** such as music and videos (macOS 14.2
  or later). Alerts don't count.
- **Mute while playing a game:** any app filed under Games, or installed by
  Steam.
- **Focus filters:** a Focus can turn sounds off or pick a switch set
  (System Settings › Focus › Focus Filters), and it goes back when the Focus
  ends. Settings › Muting is now grouped into Mute During and Mute When.
- **Spatial audio on headphones** (Settings › Sound): each key comes from
  its place around you. Speakers stay as they are.
- **Scrolling sounds** (Settings › Keys, off by default): a soft tick per
  notch, like a mouse wheel.
- **A volume slider in the menu bar menu,** like the system Sound menu.
- The volume sliders tap a Force Touch trackpad at every 10%, and the
  brightness and pitch sliders at their middle.
- **The menu bar icon dims while sounds are off,** and can show today's
  keystrokes beside it (Settings › General).
- **Choose what clicking the icon does:** open the menu, or turn sounds on
  or off. Control-click always opens the menu.
- **App icon style:** Color, Graphite, or Graphite while sounds are off.
- **What's New** opens once after an update, like this. Settings › General ›
  Help reopens it and the Welcome window, whose icon presses like a key.
- **Export daily keystroke counts** as a CSV from Settings › Activity.
- **AppleScript** can turn sounds off for a while (`set off until to
  (current date) + 30 * minutes`), turn mouse clicks, scroll sounds and the
  Return ding on and off, and set `mute after idle`.
- **Notify when the switch set changes** (Settings › General, off by
  default): a notification names the set a Focus, Shortcuts or AppleScript
  picked.
- **Clicking the menu bar icon opens the menu again.** In 1.1.2 a plain
  click often showed nothing, and only a Control-click opened it.
- **Safer updates:** ThockBox only installs an update signed with its own
  release certificate, and always checks GitHub for updates.

## 1.1.2

- **Turn Off for an Hour** in the menu bar menu: sounds come back by
  themselves, even if ThockBox is restarted in between. The menu and
  Settings say until when.
  Shortcuts has a matching action, **Turn Off ThockBox Sounds for a While**.
  AppleScript can read when it ends (`off until`).
- **Share your switch sets.** Settings → Sound → Your Sets → Export… saves a
  set you added as a folder, named in a standard save panel. Anyone can add
  it with Add Your Own, with its key mapping intact.
- **"Why Is Sound Paused?"** in the menu explains when another app's secure
  input is blocking key presses, and what to do about it.
- **VoiceOver** reads the settings properly: brightness and pitch as
  "30% brighter" or "20% lower", volume as a percentage, the shortcut as
  "Control Command K", labels on the muted-app buttons, and each bar of the
  week chart as "Monday, 1,234 keystrokes".
- **AppleScript** can turn "headphones only" and "mute when locked" on and
  off.
- **Sets removed in Finder** drop out of the menu the next time it opens,
  and sound falls back to Cream instead of going silent.
- **Report a Problem…** in Settings → General opens a new GitHub issue with
  your ThockBox and macOS versions filled in, and nothing else.
- **Adding a shared set** whose sound files are missing or broken now says
  which file is the problem, instead of adding a set that plays nothing.
  Recordings with the same name from several folders are all kept. Error
  alerts have a short title, with the reason underneath.
- **Mechvibes packs** that name a sound file they don't include now import,
  with those keys using the pack's other sounds. Before, the whole import
  failed with a message blaming the audio format.
- **Check Now** says what went wrong when it fails: no internet, GitHub
  rate-limiting your network, or GitHub being down, instead of always
  "Couldn't reach GitHub".
- **Muted apps** show their real names ("Safari", not "Safari.app"), and
  the Delete key removes the selected ones.
- **The menu bar icon** shows "off" whenever keys make no sound, including
  while Accessibility access is missing or another app's secure input is
  blocking key presses. It used to look on in those cases.
- **Settings** reopens on the tab you used last and where you left the
  window.
- **An output device you picked** (USB or Bluetooth headphones, say) gets
  the sound back when it's reconnected. It used to stay on the speakers
  until you picked the device again.
  While it's unplugged, Settings lists it as "Not Connected" instead of
  showing a blank.
- **The on/off shortcut** can't be set to something that clashes any more:
  it needs ⌃, or ⌘ with ⌥. ⌘C or ⌥E used to toggle sounds on every copy or
  accent as well, and Settings now says what works instead of just beeping.
  The shortcut is now a system hotkey, so the app in front no longer gets
  the key press as well.
- **System Default** follows the system's output again after you've
  picked another device in Settings: plugging in headphones used to leave
  sound on the speakers.
- **Sound recovers** if the audio engine can't restart right away, say on
  wake while Bluetooth audio is still connecting; it used to stay silent
  until sounds were turned off and on.
- **Install and Relaunch** no longer freezes ThockBox for a few seconds
  while it checks the download.
- **Turning sounds on with the shortcut** no longer clicks when you let go
  of ⌃ and ⌘.
- **Settings keeps its Dock icon** when the welcome window is closed while
  it's open (and the other way round), and the volume menu always shows a
  checkmark.

## 1.1.1

- Downloads are a disk image: open it and drag ThockBox to Applications.
- The in-app updater installs from disk images. If you have 1.1.0, update
  to 1.1.1 by hand once. Later updates install from the menu.

## 1.1.0

The first downloadable release, also available with
`brew install --cask bruno-alumn/thockbox/thockbox`.

**Sound**
- Every switch set plays at the same loudness, so switching sets doesn't
  change the volume.
- Add your own switch sets: Mechvibes sound packs, or a folder of your own
  recordings.
- Keys in a fast burst are struck slightly lighter than slow presses.
- Keys on ISO (European) and JIS (Japanese) keyboards play from the right
  row.
- Each output device remembers its own volume.

**Muting**
- Mute during calls and recordings, when the screen locks, after a period
  without typing, in apps you choose, or on speakers (headphones only).
- The menu says why sounds are muted when they are.

**Interface**
- A standard menu bar menu and a standard settings window with Sound,
  Keys, Muting, Activity and General tabs.
- A welcome window on first launch, and a field to try sounds before
  choosing.
- A custom on/off shortcut, and an option to hide the menu bar icon.
- A chart of keystrokes over the last week.

**Automation**
- Shortcuts actions: turn sounds on or off, set the switch set, set the
  volume. They work in Focus automations, Spotlight and Siri.
- More AppleScript properties: call mute, mute state and keystroke counts.

**Under the hood**
- The audio engine pauses after 30 seconds without a key, so ThockBox uses
  no CPU while you're not typing.
- Accessibility access carries over to updates.
- Updates show what's new, and offer the download page if they can't
  install.

## 1.0.0

The first version of ThockBox, built from source: a menu bar app that plays
real switch recordings as you type, with seven switch sets, per-row
sounds, release sounds, a tone control and AppleScript support.
