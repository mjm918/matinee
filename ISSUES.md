# Issues found while filming Kea (2026-12-30)

Found with the app built at 01:31 on 2026-12-30, driven over MCP by Claude Code. All 10 were fixed the same day. Tried on a copy of the Kea film, a small test app and a demo copy of Kea with an empty profile.

1. **The macOS "Window sharing" badge covered the red, yellow and green buttons.** Fixed. macOS puts it on every window that is streamed, so apps are now photographed about 60 times a second instead (`Recorder.start`).
2. **The camera stayed close on the last click.** Fixed. During `wait` and after a shortcut it goes to what changes, and back to the whole page for small things (`Director.chase`).
3. **The tall film cut off the sides of a wide window.** Fixed. The whole width is shown, and a close-up never cuts what it is about (`Sim.look`).
4. **One more shot after `film_finish` put the design back to Glass.** Fixed. The film keeps its design (`Studio.open`, `Studio.goOn`).
5. **An agent could not film a web browser as an app.** Changed. It may when the user says yes, and Matinee asks again in every new film, because the user is signed in to things there (`Studio.mayFilm`).
6. **Scrolling did nothing in Kea's web pages, but the answer was "Scrolled."** Fixed. Scrolls now carry the window and the place in it, and when nothing moves the answer says so (`AppStage.post`, `Studio.wheel`).
7. **Dragging did not reach Kea's Circle to Ask.** Fixed. Same cause as 6.
8. **False alarms in the safety check.** Fixed. "Clear" as a look is not deleting, only buttons right beside a field count for Enter, and when Enter is refused the answer says that the text was typed.
9. **After ⌘K, `type_text` without a ref said "No text field is in use".** Fixed. It waits a moment for the field, and otherwise lists the fields with their refs.
10. **The files were big.** Fixed. 82 MB instead of 244 MB for the 81 seconds in wide, and the picture looks the same.

## Not tried

- The question for a browser with a real click on Allow. It was only drawn as a picture.
- Films in 4K with the new file size.
