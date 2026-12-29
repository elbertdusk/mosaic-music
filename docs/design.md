# Mosaic mobile design

The design starts with the sound of a room. A single draggable lens moves
over a drawn ribbon of voices. The matte monogram belongs to the foreground
and keeps its geometry throughout the opening. The first plane of content
sits above moving light, while navigation and short actions sit in glass.

| Role | Color |
| --- | --- |
| Black opening | #000000 |
| Night backdrop | #040816 |
| Main text | #F5F5F7 |
| Aurora identity and primary action | #00D4FF |
| Ocean light | #3D9BFF |
| Secondary light | #FF4D8D |

Use the system sans family (SF on iOS, Roboto on Android). Use 34/38 for
page headings, 21 for groups, 17 for body and 15 for supporting copy.
Adapt to text scaling. Center the welcome moment and left-align reading
and interactive lists. Keep 20 points at the phone edges and cap the
reading width on tablets. Reserve the bottom for five destinations.

```
Welcome                 Home                    Room
     monogram            mark       alerts me    back   title    controls
     sound lens          greeting                activities
     welcome             featured room           active content
     sign in             explore      friends    composer / playback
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

