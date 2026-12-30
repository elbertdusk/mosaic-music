# Mosaic mobile design

The design starts with the sound of a room. A single draggable lens moves
over a record with grooves, reflected light and a curved label. The matte monogram belongs to the foreground
and keeps its geometry throughout the opening. The first plane of content
sits above moving light, while navigation and short actions sit in glass.

| Role | Color |
| --- | --- |
| Black opening | #000000 |
| Night backdrop | #040816 |
| Main text | #F5F5F7 |
| Aurora identity and primary action | #00D4FF |
| Ocean light | #3D9BFF |
| Secondary light | #8672FF |

Use the system sans family (SF on iOS, Roboto on Android). Use 34/38 for
page headings, 21 for groups, 17 for body and 15 for supporting copy.
Adapt to text scaling. Center the welcome moment and left-align reading
and interactive lists. Keep 20 points at the phone edges and cap the
reading width on tablets. Reserve the bottom for four destinations and one independent creation action.

```
Welcome                 Home                    Room
     monogram            mark       alerts me    back   title    controls
     sound lens          greeting                activities
     welcome             featured room           active content
     sign in             music        friends    composer / playback
                         saved rooms
                         floating navigation
```

## Interaction review

The supplied demo's balance and transaction motifs become a shared-room
stage and real membership lists. Keep the lens inside the illustration so
it cannot cover the account picker or a message action. Permit tap as an
alternative to drag. Avoid adding optical layers to the monogram, video
or document contents. Use the device motion setting, a manual still option
and high-contrast surfaces. Avoid rendering one platform view per list item.

Design guidance comes from UI UX Pro Max (Liquid Glass, Music Streaming and
Flutter performance) and Anthropic frontend-design. The native implementation
targets iOS 26 or later. Android and older iOS use the supplied Flutter
approach with specular rims, translucent tints, bounded blur and springs.

## Glass and motion in 0.3.0

The [Journal reference](https://github.com/elbertdusk/Trading-Journal/tree/ecf1bd01aa6db25437935fbd7c8f7cdfb2e87e6c)
informed the Apple control and motion patterns. Mosaic shares its pinned
[liquid_glass_widgets 1.33.0](https://pub.dev/packages/liquid_glass_widgets/versions/1.33.0)
dependency, iOS 27 glass theme preset, adaptive quality and spring tuning.
No journal models, trading logic, financial artwork or persistence are used.

- The four tab indices map to Home, Explore, Messages and Profile. Keep the
  create button outside the sliding indicator. A morph anchor expands it
  into a sheet with an editable draft. Successful creation resets the draft.
- The room activity rail uses inline glass tabs. Small layouts drop labels
  while keeping their accessible names. Use native segmented controls when
  available. The Flutter implementation uses a draggable glass indicator.
- With Reduce Motion, use the lower quality setting on both rails, the
  Cupertino sheet and a static record. The welcome record turns once.
  Each room uses the same record colour in its thumbnail and spotlight.
- Group preferences in a shared surface and use hairlines in long lists.
  The monogram and the Google button keep their original colours.
- Music search can be opened from either Home or Explore. Favourites store
  labels in per-account secure device storage. A minimized room can receive
  a request from the library. Personal playback uses the same background
  audio handler as a room and cannot replace active shared listening.
- Messages filters use the unread count and online state sent by the server.
  Withheld presence never counts as online.

[Glass](../lib/core/liquid.dart) clips background blur to a rounded shape,
draws a diagonal tint, an edge highlight and a shallow reflection, then
paints foreground content. The demo defaults use a 28-point radius and
24-point blur. Repeated rows omit the filter. Press targets compress to 95.5%
with a damped spring (mass 1, stiffness 460, damping 29). Reversing
direction preserves velocity on release or cancellation. The sky uses three
moving lights on a 14-second cycle and a still setting in Appearance.
The first opening targets 2.45 seconds and a restored session targets
850 ms. Slow frames can extend the opening to keep the particles visible.

Mosaic pins [native_liquid_glass 0.3.2](https://pub.dev/packages/native_liquid_glass/versions/0.3.2).
Check platform support before presenting any native control. Android and
older iOS use Cupertino and Flutter painting. Test the following on iOS 26+
with VoiceOver, large text, keyboard dismissal and interactive route pops.

| Area | Integration |
| --- | --- |
| Navigation | Journal-style Flutter tab rails, native navigation bar, toolbar, route observer and SF Symbols |
| Account, appearance and access | Date picker, color picker, stepper, segmented control and toggles |
| Discovery and media | Search bar, search scaffold, button group, menu and slider |
| Actions and status | Button, activity indicator, progress view, action sheet alert and help sheet |
| Motion and sound illustration | Native glass container, shape configuration and spring animation |

The package's popover method accepts a widget builder but does not pass the
content to UIKit in this release. Room help uses an anchored Flutter glass
popup where a native help sheet is unavailable. The alert and sheet APIs
share one presenter channel. Use one native presenter family per layout.
The media search scaffold delegates tab changes to the Flutter media panel.
Keep the player and document surface unobscured and retain the existing
permissions, pause rules and authorization checks.

## Visual checks and assets

The [layout suite](../test/layout_test.dart) drives five real destinations
using synthetic accounts and rooms. It also checks lens gestures and sign-in
access in portrait, landscape, tablet and a narrow viewport at double text
size. Linux CI stores six review PNGs in the `mosaic-layout` artifact. Their
review font differs from the platform fonts. The Android 11 emulator captures
the actual welcome screen separately with the system font and status bars.
Use physical devices to assess rendering cost and native controls.

The [Google mark](../assets/brand/google.svg) on the white sign-in surface
comes from [Google FirebaseUI](https://github.com/firebase/firebaseui-web/blob/master/image/google.svg).
The source copyright is preserved and the [license](../licenses/firebaseui-web.txt)
is included. The mark identifies the sign-in provider only.
