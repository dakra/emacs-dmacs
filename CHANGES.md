# Changes to GNU Emacs

The patches that emacs-dmacs adds to GNU Emacs `master`, most of them
written by an LLM.  Each entry starts with the title of its commit on the
branch `dmacs`.

## GPU display backend

### Cursor, windows and video

- **Metal: add a smear cursor animation**:
  the `smear` value of `gpu-cursor-animation`, which stretches the
  cursor from the old cell into the new one.
- **Metal: shorten the smear for short cursor moves**:
  the `smear` cursor takes less time for moves of less than 100 pixels.
- **Put the controls of gpu-video-mode in one line**: the times are on both
  sides of the progress bar.  With `gpu-video-controls-inside`, the
  controls cover the bottom of the video, and only while they are needed.
- **Draw cursor effects with Ghostty shaders**: with `shader` as the value
  of `gpu-cursor-animation`, the file in `gpu-cursor-shader` draws the
  effect of a cursor move, on macOS and on GNU/Linux.
- **Let the cursor slide to a place nearby**: the `smooth` value of
  `gpu-cursor-animation`, which is the default.  The cursor slides while
  you type and move along a line or to an adjacent one, and jumps to other
  places.  `gpu-cursor-effects-while-typing` is on by default.
- **Let the blinking cursor fade**: with `gpu-cursor-blink-fade`, the
  cursor of `blink-cursor-mode` appears and disappears gradually.
- **Show an image behind the text**: `gpu-background-image` is a file with
  an image that fills the frame behind the text, on macOS and on GNU/Linux.
  `gpu-background-image-opacity` is how strongly it shows.
- **Metal: draw a border around the selected window**:
  the selected window of the focused frame is outlined, see
  `gpu-window-border-width` and `gpu-window-border-color`.
- **Metal: dim the windows other than the selected one**:
  an optional overlay on the other windows of the focused frame, in
  the frame's background color or a color of your choice, see
  `gpu-inactive-window-dim` and `gpu-inactive-window-dim-color`.
- **Metal: flash the newly selected window**:
  With `gpu-window-flash`, the window that becomes the selected one
  flashes for the given number of seconds: an overlay in the
  foreground color that starts with the opacity
  `gpu-window-flash-opacity` and fades out.
- **Metal: fade in child frames**:
  A child frame, such as the popup of a completion package, fades in
  over `gpu-child-frame-fade-in` seconds when it is shown.
- **Give child frames round corners**: popups have round corners with a
  radius of `gpu-child-frame-corner-radius` pixels, and their border follows
  them.  What is below shows through the corners.  The frame parameter
  `corner-radius` sets the radius of a single child frame.
- **Give windows round corners and a gap**: `gpu-window-corner-radius` is the
  radius of the corners of windows, which the border follows, and
  `gpu-window-gap` the space between the windows and around them, in place
  of the window dividers and the internal border.  With
  `gpu-inactive-window-border-color`, the windows other than the selected
  one have a border, too.  All three are off by default.
- **Give boxes around text round corners**: `gpu-box-corner-radius` is the
  radius of the corners of boxes, such as buttons and the labels of
  `org-modern`, by default 5.  The box around a whole mode line, header line
  or tab line stays square.  The `:box` attribute of a face has the
  new element `:radius`, a number or a pair for the upper and the lower
  corners, with which tabs look like those of a web browser.  Over a
  background image, a box in the color of the background no longer hides it.
- **Draw the divider above the minibuffer when it shrinks**: the bottom
  divider of the windows above the minibuffer no longer stays in the color
  of the background after the minibuffer got smaller.
- **Metal: draw box-drawing characters from their cell**:
  box-drawing characters, block elements, braille patterns and the
  powerline separators are drawn by the backend to fill their character
  cell, so lines and blocks join across cells and lines whatever the
  font and the line spacing.  A character that a `min-width` display
  property pads, as terminal emulators do for the glyph of a fallback
  font, fills the padded cell.  `gpu-builtin-box-drawing` turns this
  off.  Wavy underlines are drawn by the same rasterizer, as the
  zigzag that NS strokes.
- **Metal: control speed, volume and frame steps in gpu-video-mode**:
  keys as in mpv: the up and down arrows jump by
  `gpu-video-seek-long-step` seconds, Shift with the left and right
  arrows by one second, `[`, `]`, `{`, `}` and DEL change the playback
  speed, `9`, `0` and `m` the volume, `.` and `,` step one frame, `p`
  pauses and `f` toggles fullscreen.
- **Metal: show rotated videos upright**: such as those of a phone that was
  held upright.
- **Show canvas images from a source outside of Lisp**: a dynamic
  module can give a canvas image a source (`gpu-canvas-set-source`,
  `src/canvas-source.h`), from whose memory the compositor thread draws
  the newest picture.  The video of a web page, for example, goes on while
  Lisp is busy, and takes no time of redisplay.

### macOS (Metal)

- **Add a Metal GPU display backend for macOS**:
  a GPU renderer for Cocoa frames, imported from the
  [emacs-gpu](https://github.com/tanrax/emacs-gpu) fork by Andros
  Fenollosa (Metal driver only).  It adds cursor animations and buffer
  cross-fades, configured through `lisp/gpu.el`.
- **Metal: support translucent backgrounds**:
  the `alpha-background`, `ns-alpha-elements` and `ns-background-blur`
  frame parameters.
- **Metal: fix crashes, scrambled text and cursor glitches**:
  fixes for the three commits above.  Deleting a child frame and starting
  `emacs --daemon` no longer crash, text no longer turns into wrong glyphs
  when the glyph atlas fills up or a font is reopened, characters shown as
  a hex-code or acronym box are no longer blank, text in a face with a box
  sits inside the box, emoji have their full size, fonts without an italic
  or bold variant are slanted or emboldened like on NS, ink that reaches
  out of a character's cell (the end of an italic run, a swash) is no
  longer cut off, a ligature stays complete under the box cursor,
  characters that the font lacks show its placeholder box, underlines
  follow the underline options like on NS, text is as bold and placed as
  exactly as there, images show the underline of their face and a box
  cursor, the box cursor on a tab is one column wide, a frame that comes
  to a display with another scale factor draws at that scale, frames on
  displays with different scale factors do not rasterize their glyphs again
  whenever another one is drawn, all frames share the texture for scrolling,
  which takes 30 MB for a frame that fills a large display, the internal
  border of a frame is drawn, a child frame keeps its text when the echo
  area changes height, switching windows plays the cursor animation once,
  scrolling no longer leaves a stale cursor box behind, canvas images
  update after `canvas-refresh`, a black cursor keeps its color,
  `ns-alpha-default` applies behind text, and faces with a `:stipple` (the
  bars of indent-bars) and xwidgets are drawn.
- **Metal: pace presents by the display refresh**:
  redisplay no longer waits for a free drawable, so code that calls
  `message` in a loop is not slowed down by the GPU.
- **Metal: present from a compositor thread**:
  a separate thread shows the frames and runs the cursor animations,
  cross-fades and inline video.  They keep running while Lisp is busy,
  and an idle Emacs no longer wakes up for them.  The surfaces that the NS
  renderer draws on are freed, which saves 30 to 60 MB for a frame that
  fills a large display.
- **Metal: use the backend for child frames**:
  A child frame of a frame that uses the backend uses it as well, also
  when a package such as posframe or corfu creates it with
  `after-make-frame-functions` bound to nil.  Its `alpha-background`
  then takes effect.
- **Metal: add a present latency log**:
  `M-x gpu-latency-report` shows how long key presses and redisplay take
  to reach the screen.
- **Metal: add causes and GPU times to the latency log**:
  `M-x gpu-latency-report` also counts the presents by what caused
  them (drawing after input, other drawing, a cursor effect, the
  cross-fade, a video frame or a change outside redisplay), and shows
  how long the graphics processor took for a present and how long the
  present then waited for the display.
- **Metal: report the state of the glyph atlas**:
  `M-x gpu-status` and `gpu-draw-stats` tell how full the texture
  with the rasterized glyphs is, and how often it started over because
  it was full.
- **Metal: remove the scroll easing options**:
  `gpu-scroll-easing`, `gpu-scroll-duration` and `gpu-set-scroll` had
  no effect and are gone.

### GNU/Linux (OpenGL)

- **Add an OpenGL driver for the GPU display backend**:
  a GTK 3 or PGTK build draws its frames with OpenGL ES 3 if the libraries
  are there; the configure option `--without-gpu` turns that off.  It draws
  text, images and the other elements of a frame.
- **OpenGL: present the frames in a thread**: a thread of its own copies
  what Emacs has drawn to the window, at most once per refresh of the
  display.  Emacs does not wait for the window system, and a key costs
  less time.
- **Share the effects of the GPU display backend between the drivers**:
  the cursor effects, the border, dimming and flash of the selected
  window, the cross-fade and the latency log are in files of their own,
  without calls to Metal, so that the OpenGL driver can get them.
- **OpenGL: draw the effects**: the cursor effects, the border, dimming
  and flash of the selected window and the cross-fade look and move on
  GNU/Linux like on macOS, also while Lisp is running.
- **OpenGL: draw child frames**: a child frame of a frame that uses the
  backend uses it as well, and fades in with `gpu-child-frame-fade-in`.
  On Wayland, `raise-frame` and `lower-frame` also have an effect on
  child frames that overlap, unlike with the stock renderer.
- **OpenGL: support translucent backgrounds**: the frame parameter
  `alpha-background` works like with the stock renderer.
- **OpenGL: add input and screen times to the latency log**:
  `M-x gpu-latency-report` shows how long key presses and redisplay take
  to reach the screen.
- **OpenGL: show new text without waiting for an effect on Wayland**:
  while a cursor effect runs, a key press reaches the screen one refresh of
  the display earlier.
- **OpenGL: play videos with libmpv**: videos in buffers, in
  `gpu-video-mode` and with `gpu-video-insert`, also play on GNU/Linux,
  there in more formats, such as Matroska and WebM.  The library of the
  player mpv is optional: Emacs looks for it when the first video is
  opened.  On macOS the player says why it cannot play a file.
- **Add a Nix flake**: `nix run github:dakra/emacs-dmacs` builds and starts
  Emacs, and NixOS can install it, see [INSTALL.md](INSTALL.md#nix).

## Speed

- **Refresh canvas images faster on NS**: a `canvas-refresh` of a large
  canvas takes about a sixth of the time.
- **Make single-char-property scans skip unrelated changes**:
  `next-single-char-property-change` and its `previous-` variant take
  time in proportion to the changes of the property asked for, not to
  those of every text property and overlay on the way.
- **Cross invisible text in one step in motion and redisplay**:
  moving over hidden text (folds in Org, outline, hideshow, Magit)
  takes one step per stretch of hidden text, however many faces or
  other properties change inside it: forward and backward, in the line
  motion commands and in redisplay.
- **Free realized faces only when a face change requires it**:
  changing an attribute of a named face redisplays the frame's windows
  but keeps the realized faces and the glyphs on screen that do not
  change, unless a basic face, a fringe bitmap's face, a face remapping
  or a mouse highlight depends on the face.
- **Eglot: don't scan semantic tokens from buffer start per chunk**:
  painting the semantic tokens from a language server takes about the
  same time anywhere in a buffer.  The tokens before the text being
  fontified are gone through once for each answer of the server and
  each change of the text, not once for every chunk of text.
- **Don't parse all text as HTML in 'markdown-ts-mode'**: typing in a
  Markdown file of 200 KB takes about a tenth of the time, and text such as
  `<kbd>` in a code span is not highlighted as HTML.
- **Make highlighting of long tables fast in 'toml-ts-mode'**: typing in a
  TOML file with a table of hundreds of entries is not slow.
- **Make one kill in 'copy-matching-lines' and 'kill-matching-lines'**:
  with 10,000 matches they take milliseconds instead of seconds.
- **Make the generic Imenu index faster with many items**:
  an index with thousands of items takes less than half of the time.
- **Make the set functions of seq.el faster on long sequences**:
  `seq-uniq`, `seq-union`, `seq-intersection`, `seq-difference` and
  `seq-group-by` take time in proportion to the length of the sequences
  with the usual test functions.
- **Don't scan the whole buffer for ElDoc between top-level forms**:
  moving between the top-level forms of a long Emacs Lisp file does not
  parse the whole buffer.
- **Read each file of a diff once for its highlighting**: `M-x diff`
  reads each of the two files once, not for every hunk.
- **Refontify Elisp buffers only after loading a macro**:
  loading a file that defines no new macro does not fontify all Emacs Lisp
  buffers again.
- **Lay out the text of a window only once in 'try_window'**:
  a full redisplay of a window takes up to half of the time less.
- **Find open fonts whose driver chose the size**:
  faces that are realized again reuse the open fonts, also with the
  default font of `emacs -Q` on NS.
- **Don't copy changed text when undo is disabled**:
  `translate-region` and `subst-char-in-region` do not copy the text for
  an undo list that is disabled.
- **Keep 50 compiled regexps instead of 20**:
  modes that use many regexps in turn compile them less often.  Fontifying
  a C file and parsing an Org file take about a tenth of the time less.
- **Make wide ranges faster in 'skip-chars-forward'**:
  `skip-chars-forward` with a range of many non-ASCII characters is fast
  on ASCII text.
- **Move over many characters at a time to an LSP column in Eglot**:
  moving to a column that a language server reported is fast on long
  lines.
- **Eglot: find the positions of Imenu items in one pass**:
  the first `consult-imenu` or `imenu` after a change in a file with some
  thousand lines takes 17 instead of 160 ms.
- **Look up file names less often in 'file-in-directory-p'**:
  `file-in-directory-p` takes a third of the time for a file inside the
  directory.  Magit calls it twice for each hunk that it highlights.
- **Refine diff hunks without temporary files and processes**:
  Diff mode, Magit and Smerge mode find the changed words of a hunk in
  Emacs itself instead of running `diff` for every change, which takes a
  fifth to a tenth of the time for the hunks of a usual commit.
- **Don't look for whitespace-sensitive tags if there are none**:
  `indent-region` in `sgml-mode` takes time in proportion to the size of
  the region, not to its square.
- **Make 'sgml-pretty-print' fast on long lines**:
  formatting 7 KB of XML without newlines in `nxml-mode` takes 0.4
  seconds instead of ten, and the time no longer grows with the square of
  the size.
- **Keep redisplay optimizations after a temporary narrowing**:
  when Lisp code narrows the buffer for a moment before it changes the
  text, as `count-lines` does, only the changed lines are laid out
  again.  Typing in C buffers is one such case.
- **Redisplay only the changed lines in windows that are not selected**:
  new text in another window, such as the output of a program, does not
  lay out that window in full.
- **Search only the commands when completing in 'M-x'**:
  with many packages loaded, completion reacts faster to each character
  typed after `M-x`.
- **Complete the names in 'C-h f' and 'C-h v' faster**:
  the candidates of `C-h f` and `C-h v` take a tenth of the time.
- **Remember the repository URL for 'bug-reference-mode' per directory**:
  once the URL is found, opening other files of the directory with
  `bug-reference-prog-mode` runs no Git commands for it.
- **Fontify only visible lines of folded text**:
  the first display of a folded Org, outline or hideshow buffer, and
  scrolling in it, do not fontify the hidden text.
- **Do not count lines from the start of the buffer on every redisplay**:
  with the line number in the mode line, moving point and scrolling in a
  large buffer take as long as in a small one.  The number is also right
  after narrowing.
- **Highlight the current line in redisplay**:
  moving by a line with `hl-line-mode` or `global-hl-line-mode` is about
  four to six times as fast.  The highlight also follows point when process
  output or a timer moves it.  Buffers with a `hl-line-range-function`
  still use an overlay.
- **Look up the face of boxed text once per run**:
  a page of boxed text takes about a third less time.
- **Look for static compositions only as far as for automatic ones**:
  scrolling colored text with ligatures or other composed characters takes
  up to a fifth less time.
- **Don't search the local variables of a buffer on each 'let'**:
  binding a variable that has a buffer-local value elsewhere, which
  redisplay does several times per line, does not get slower with the
  number of local variables of the buffer.
- **Cairo: cache the glyph codes of a font**:
  a page of text takes about a third less time.
- **Move up fast over lines that overlays show as strings**: `C-p` below a
  Markdown table of 100 rows takes 5 ms instead of 30 with
  `markdown-ts-appear`, and 5 instead of 69 below 200 rows.  Each step went
  back to the first row.

## Display

- **Keep the image transform across canvas-refresh on NS**:
  a canvas image keeps its `:scale` (and smoothing) after
  `canvas-refresh`.
- **Recompute composition stop after skipping invisible text**:
  a composition before or inside invisible text does not disturb the
  columns that `current-column`, `move-to-column` and `compute-motion`
  count for the text after it.
- **Notice changes of a face's ':inherit' attribute**:
  setting a face's `:inherit` attribute to nil updates the display, and
  setting it to the value it already has does not redisplay the frame.
- **Don't draw text twice in a row cut off at the top of a window**:
  text in a row that is cut off at the top of a window, as in pixel
  scrolling, does not get darker with each change in the window.
- **Erase a hollow cursor without erasing its surroundings**:
  the cursor of a window that is not selected does not take letters or a
  part of the header line with it when it goes.
- **Recognize invisible text after a composition**:
  columns and lines are counted right when a composition comes before
  invisible text.
- **Don't return an outdated value from 'current-column'**:
  `current-column` notices changes of `tab-width`, the overlays and the
  other things that a column depends on.
- **Don't take point from an old glyph row when a header line appears**:
  point does not jump to an unrelated position, which could be beyond the
  end of the buffer and crash Emacs, when a window gets a header line and
  a new start at the same time.
- **Find the position of text that a string or display table shows**:
  `C-n` from a heading below a folded one keeps its column in Org, also
  when a string is shown for the star, and popups are placed right in lines
  with `whitespace-mode` and a prefix or line numbers.
- **Find the position of an image that wraps to the next line**: `C-n` from
  an image, an icon or a stretch of space at the start of a wrapped line
  keeps its column, and popups there are not one line too high.
- **Move up by the right number of lines in long wrapped lines**:
  `C-u 5 C-p` and scrolling by lines go to the right line in paragraphs of
  one long line with a small or proportional font or with hidden text.
  `C-p` doesn't skip a screen line that ends in a tab or wide space, and
  doesn't say "Beginning of buffer" below one.
- **Don't count the glyphs of a newline in 'move-to-column'**:
  with the newline mark of `whitespace-mode`, moving to a column past the
  end of a line gives the column of the end.
- **Move down right in a line that starts with invisible text**:
  `C-n` goes to the next screen line if the first one starts with hidden
  markup and has an overlay string, such as an inlay hint.
- **Go to the start of a line that starts in a wrapped overlay string**:
  behind ghost text of a completion or an inlay hint that wraps, `C-a` in
  `visual-line-mode` does not go forward to the next screen line.
- **Go on in the right one of several overlay strings**:
  point is in the right column of a scrolled line after several overlay
  strings at one position.
- **Show a window start in bidi text like the rest of its line**:
  a window that starts at a Hebrew or Arabic word shows the line's number
  and joins the letters.
- **Don't start a window at the end of its buffer**:
  a window that gets wider while it shows the end of a long last line does
  not become empty.
- **Don't keep screen lines that start at another place in a string**:
  editing a line with an overlay string of several lines does not crash
  Emacs or hide a part of the string.
- **Don't redisplay bidi text from an outdated position**:
  changing a line that mixes text directions, such as a Hebrew comment in
  a program, shows the right text and does not crash Emacs.
- **Update the line numbers below an inserted or deleted line**:
  `display-line-numbers` shows the right numbers after `RET` or `C-k` in
  programming modes, also with the default faces.
- **Draw the last pixel of the border between windows**:
  the vertical border between two windows reaches the mode line.
- **Don't scroll bidi text when a window is displayed again**:
  a window with a large `scroll-conservatively` does not move by itself
  when its first line has Hebrew or Arabic text.
- **Scroll less past point when lines have different heights**:
  a window with a large `scroll-conservatively` does not scroll several
  lines too far when lines have different heights.
- **Draw the cursor over a mouse highlight in its own row**:
  a mouse highlight over a right-to-left line shows one cursor, not two.
- **Remove the arrows of an old message from the fringes**:
  a short message after one of several lines leaves no arrow behind.
- **Highlight the current line's number when redisplay moves point**:
  with `display-line-numbers`, the number of the current line has its own
  face also when point had to move because the window start did, for
  example in a window that is not selected.
- **Update the mode line's line number when point crosses hidden lines**:
  the mode line shows the right line after `C-e` or `C-a` on a fold.
- **Erase the left overhang of a glyph also in rows of equal length**:
  scrolling a line horizontally by one column leaves no part of a ligature
  behind.
- **Erase the overhang of a ligature that hscrolling cuts**:
  no part of a ligature of three or more characters stays on the screen when
  the text of a horizontally scrolled line changes.
- **Erase the hollow cursor when a window is no longer hscrolled**:
  moving from an empty line in a horizontally scrolled window does not
  leave a second cursor behind.
- **Redisplay other windows after scrolling them horizontally**:
  side-by-side windows on a buffer with long truncated lines and line
  numbers do not keep showing the text at the old position.
- **Don't signal an error in a window whose buffer was narrowed**:
  when Lisp code narrows a buffer, redisplay does not stop with
  `args-out-of-range` because of another, horizontally scrolled window of
  that buffer.
- **Scroll horizontally after a resize during redisplay**:
  a window with long truncated lines shows its cursor when the frame gets
  narrower while Emacs redisplays, which happens at random during a
  resize.
- **Don't show a line of an overlay string twice after scrolling**:
  code lenses, inline suggestions, errors below a line and inlay hints are
  intact after `C-n` or `C-p` scrolls the window, and the cursor is on the
  right line.
- **Don't show an overlay string at the end of the buffer twice**:
  inlay hints, suggestions and fringe symbols at the end of a buffer
  without a final newline are not shown again below the last line when
  lines above are deleted.  A code lens above the last line of the
  window is not shown twice either.
- **Put the cursor on the text below a 'before-string' that ends a line**:
  after scrolling back with `M-v`, the cursor is not at the end of a code
  lens above point's line.
- **Redisplay other windows after 'buffer-swap-text'**:
  a window that is not selected shows the new text.
- **Show the line prefix before a space at the window start**:
  the first row of a window, and a continued line, keep their indentation
  when they begin with a space from a `display` property, as tables of
  org-modern do.
- **Fontify a line before reading its prefix**:
  a `line-prefix` that font-lock changes is shown at once, not one redisplay
  later.
- **Don't leave a window blank because of a prefix in a string**:
  a window that starts inside a wrapped line with an indentation, as
  `visual-wrap-prefix-mode` makes it, shows its text also if an overlay string
  of several lines, such as a code lens, is at point.
- **Keep the first character after a wrap prefix whole on terminals**:
  Emacs does not hang if the indentation of a wrapped line, as
  `visual-wrap-prefix-mode` or `org-indent-mode` make it, leaves too little
  room for a TAB or a double-width character in a narrow window.  If it leaves
  one column, the rest of the text is shown too.  `C-n` does not skip screen
  lines after a TAB that is cut off at the edge of a narrow window.
- **Continue a display table entry after a wrap prefix**:
  if a line wraps inside of a character that is shown as several, such as `^A`
  or a TAB in `whitespace-mode`, the next line does not repeat its beginning.
  With little room after the prefix, Emacs hung, or never showed the text
  after it.  The `...` of hidden text is not missing at the start of a
  wrapped line.
- **Don't skip text when fontification removes a 'display' property**:
  no characters are missing after an edit in a line whose markup is shown as
  something else, such as the bullet of a Markdown list.
- **Give a tab the right width after an edit in a wrapped line**:
  text after a tab stays in its column when a wrapped line with
  double-width characters, or with a background up to the edge of the window,
  is changed.
- **Do not reuse rows that look different at the window start**:
  after point leaves the window, no row in the middle lacks its ellipsis,
  and a box over several lines has no edge in the middle.
- **Keep the transparency of SVG images**: an icon no longer has a solid
  square behind it in a translucent frame or over a background image, as on
  the buttons of the tab bar.
- **Update the fringe when a row changes its height**:
  the arrow of a cut-off line has the height of its row.
- **Don't show the fringe bitmap of an earlier row in the first row**:
  the mark of a breakpoint or an error is not shown in the first row of a
  window that starts in the middle of its line.
- **Redraw the fringes when their face is remapped**:
  the fringes change with the text when a mode gives a buffer another
  background.
- **Redisplay after removing one of several remappings of a face**:
  a window that is not selected shows the right face when one of two modes that
  remap it is turned off.
- **Redraw a window that gets other fringes with a window configuration**:
  the text and the cursor are at the right place after restoring a window
  configuration with other fringe widths or another side of the scroll bar.
- **Draw a glyph again when its height changes**:
  no part of the old cursor stays when the space below it is replaced by one of
  another height, as after `C-k` with `line-spacing`.
- **Show the number of the second line**:
  with `display-line-numbers`, line 2 has its number also after `M->` `M-<`.
- **Show a line prefix in the face of the text after it**:
  a `line-prefix` that is a space or an image does not get the background of
  the line above.
- **Limit the width of the text area**: `text-area-width-mode` wraps long
  lines at `fill-column`, or at the number of columns in `text-area-width`,
  and `text-area-center` puts the text in the middle of the window.  The
  limit counts characters of the buffer's font, also after `C-x C-+`, and
  line numbers do not count.  The display margins of other packages keep
  their width, and clicks beside the text work.  A line runs along the right
  edge of the text, also beside wrapped lines and below the end of the
  buffer; `text-area-border` removes it or adds one on the left.
- **Add indent guides**: `indent-guides-mode` shows vertical lines at the
  levels of the indentation.  Redisplay draws them from the columns of the
  text, without text properties or overlays, also on blank lines, in tabs, in
  proportional fonts and in lines that are scrolled horizontally.  The guide
  at the level of point stands out (`indent-guides-highlight`), and with
  tree-sitter those outside of the function, statement or YAML block around
  point are dim (`indent-guides-scope-nodes`) or hidden
  (`indent-guides-scope-only`).  `indent-guides-depth-faces` gives them a
  color for each level.  Arguments that are aligned with an open bracket have
  no guides for the space before them, and `indent-guides-flat-brackets`
  leaves out those of nested brackets.  In a window with 59 lines of Python,
  moving to the next line takes 0.18 ms with the guides and 0.15 ms without.
  Text terminals show them as characters.

## Crashes and hangs

- **Signal an error when reading from a marker without buffer**:
  `read` from a marker that points nowhere signals an error instead of
  crashing.
- **Signal an error for an undefined coding system of a process**:
  making a process with a unibyte buffer and an undefined coding system
  signals an error instead of crashing.
- **Fix problems with characters that Big5 and Shift JIS lack**:
  `encode-big5-char` and `encode-sjis-char` signal an error for a
  character without a code, such as an emoji, instead of crashing, and
  the characters of the second plane of JISX0213 have their own codes in
  Shift JIS.
- **Fix 'mapconcat' when the function shortens the list**:
  `mapconcat` with a function that shortens the list neither crashes nor
  adds separators.
- **Handle killed buffers in primitives that read the text**:
  primitives that read the text of a buffer signal an error for a killed
  one instead of crashing.
- **Let Lisp code print while an object is being printed**:
  `print-unreadable-function`, output functions and change hooks can
  print, and change the object that is being printed, without wrong output
  or a crash.
- **Check the arguments of primitives that crashed**:
  a number of primitives signal an error for an argument of the wrong type
  instead of crashing.
- **Don't crash on a 'user-error' without data**:
  a command that signals a `user-error` without data does not crash Emacs.
- **Let Lisp code read while an object is being read**:
  input functions and the lookup of `\N{...}` names can call `read` or
  load a file while an object is being read.
- **Don't crash or hang on a face reference that contains itself**:
  a `face` property that contains itself neither crashes Emacs nor makes
  redisplay loop.
- **Detect face inheritance cycles that go through a list**:
  setting a face's `:inherit` to a list of faces signals an error if the
  face inherits from itself that way.
- **Check the types of the suffixes in 'get-load-suffixes'**:
  a wrong value in `load-suffixes` signals an error instead of crashing.
- **Don't abort when another thread closes a descriptor**:
  Emacs does not abort when a thread closes the descriptors of a process
  while another one waits for output.
- **Allow change hooks to modify the text that is about to change**:
  functions in `before-change-functions`, `after-change-functions` and the
  hooks in text properties can edit, narrow or kill the buffer without
  corrupting its text or crashing Emacs.
- **Don't loop in redisplay when the window start cannot move**:
  Emacs does not hang when a line that is almost as tall as the window,
  such as one with an image, comes after an overlay string with a newline
  and `scroll-conservatively` or `scroll-step` is set.
- **Don't abort when a line does not fit into the window with its string**:
  with `scroll-conservatively` above 100, moving point to an image after an
  overlay string of many lines does not abort Emacs.
- **Don't abort when a scroll hook displays a message**:
  functions in `window-scroll-functions` can call `message` without
  aborting Emacs, also if resizing the echo area signals an error.
- **Don't leave old text in the window when a line does not fit**:
  with `scroll-conservatively` above 100, a window in which point's line
  does not fit below the string before it shows its text and the cursor.
- **Don't abort when measuring text after a long string**:
  `window-text-pixel-size` works at the end of a buffer that is shorter
  than the overlay string before it.
- **Don't crash when a row starts in a string before invisible text**:
  moving point in a truncated line, or changing it, does not crash Emacs
  when an overlay string starts the invisible text at its beginning.
- **Don't crash on a mirrored truncation or continuation glyph**:
  a display table can give these glyphs a face and a character that has a
  mirror image, such as `⌋` or `(`, without crashing Emacs.
- **Don't crash when a screen line starts in an ellipsis**:
  a folded line in a buffer with non-ASCII text does not abort Emacs.
- **Don't abort when moving by lines over a string at the end**:
  with `visual-line-mode`, `C-n` and `C-p` neither abort Emacs nor skip a
  line when the buffer ends in text with a `display` property and an
  overlay string with a newline, and `window-text-pixel-size`, which
  popups use, does not signal an error there.
- **Call the sentinel when a :nowait connection fails early**:
  `url-retrieve` and other asynchronous connections report an unknown or
  unreachable host instead of waiting forever, and EWW shows why it could
  not connect.
- **Open datagram processes with :nowait at once on GNU/Linux**:
  sending text to such a process does not hang Emacs.
- **Call the callback of `url-retrieve` once after a failed connection**:
  a callback that kills its buffer does not run a second time.
- **Don't loop in `list-packages` when the archives have no contents**:
  when no archive can be reached and none is cached, `list-packages`
  reports the failed download instead of repeating it forever.
- **Don't loop in Proced when the field at point is no longer listed**:
  changing the format with `F`, or updating the list of processes, does
  not hang Emacs when the process at point is shown without that field.
- **Don't loop in Org over a region that starts inside a line**:
  `C-c C-t` and other commands that work on each heading in the region do
  not hang when the region starts at the second star of a heading.
- **Don't loop in Org after moving an element**:
  `C-c C-t` and other commands do not hang when text is typed at the end
  of the buffer after `M-<down>` or `M-<up>` moved a paragraph.
- **Don't loop in Org over a list at the end of the buffer**:
  deleting the last characters of the buffer after a change above the list
  does not hang Emacs.
- **Don't loop over a tab in a narrow window with line numbers**:
  text after a tab is visible in a terminal window of about ten columns,
  and moving over it does not hang Emacs.
- **Don't read past the rows in 'window-lines-pixel-dimensions'**:
  the function stops at the last row of the window.
- **Fix a freeze when scrolling down with only hidden text above**:
  `scroll-down-command` does not hang when all text above the window is
  hidden and an overlay string of several lines comes after it.
- **Don't hang in lines hidden by selective display that have a string**:
  `C-x $` in a buffer that shows notes with a newline in a hidden line, such as
  diagnostics below the code, does not hang Emacs.  Text after such a string in a
  truncated line is shown.
- **Don't hang in 'line-number-at-pos' outside of the narrowing**:
  narrowing a buffer that Eglot manages, for example with `C-x n d`, does not
  hang Emacs when an answer of the server comes at the same moment.
- **Block input while the default face is replaced**:
  switching off a theme does not crash a Cairo build when a frame appears
  at the same moment.
- **Don't quit while the size of a frame is adjusted**:
  `C-g` at the moment when the menu bar appears does not crash GTK builds,
  and a frame has the right size after `C-g` while the tool bar is removed.
- **Don't abort at SIGTERM during a garbage collection**:
  a busy Emacs that is told to end, as at a logout, runs `kill-emacs-hook` and
  saves its auto-save files.
- **Don't handle SIGTERM in the middle of display code**:
  an Emacs that is told to end while it draws finishes `kill-emacs-hook` instead
  of crashing or hanging in it.
- **Don't loop in 'hs-hide-all' over comments in tree-sitter modes**:
  `hs-hide-all` does not hang when a comment after code comes below lines with
  comments, or when the first line is an indented comment.
- **Don't loop in hideshow when the narrowing ends in a folded block**:
  showing the block with `hs-allow-nesting` does not hang.
- **Leave file descriptors for the rest of Emacs when watching files on macOS**:
  Emacs can still open files and start processes when a project has more
  directories than can be watched.
- **Show only the error when listing the files of a project fails**:
  Emacs does not freeze for seconds to minutes when `find` cannot read one of
  many files, as when Eglot looks for directories to watch around a script that
  is not in a project.
- **Don't loop in Dired when 'ls' fails**:
  `RET` on a directory that `ls` may not read, such as `~/.Trash` on macOS
  without Full Disk Access, shows the error and leaves point in other buffers
  alone.
- **Don't crash when fontification removes a string that is displayed**:
  a line that starts in a string of several lines, from a `display` property or
  an overlay, can lose it while the lines below are fontified; a window that is
  scrolled horizontally then does not crash Emacs.
- **Don't crash on X11 when a child frame that has the focus is deleted**:
  the parent frame can have redirected its focus to it, as for the child frame
  in which completion reads.
- **Don't exit when a timer deletes a frame that is being deleted (X11)**:
  Emacs ended without a question if a timer deleted a frame while
  `delete-frame` waited for the clipboard manager.
- **Don't crash when a frame is made during the deletion of its parent**:
  a popup that a timer or a function in `delete-frame-functions` shows on a
  frame that is being deleted, or a frame that uses its minibuffer, does not
  crash Emacs.
- **Don't hang when a frame is created while two prompts are open**:
  the minibuffers move to the new frame completely before an event of the
  window system is handled.
- **Don't loop over a timer while a key is unread**:
  a timer that redisplays each time it runs does not keep a command from
  being read that Lisp code put into `unread-command-events`.
- **Read process output while a timer is always due**:
  when a redisplay takes longer than the interval of a repeating timer,
  Emacs still reads the output of processes, answers `emacsclient` and ends
  `sit-for` in time.
- **Don't abort on a tab that is wider than the window**:
  motion by screen lines over such a tab, which a small window or a large
  `tab-width` can give, does not abort Emacs or end up at the wrong position.
- **Keep the strings that a text terminal shows from being freed**:
  a garbage collection does not free strings that redisplay still takes from
  the last state of a terminal.

## Search

- **Add PCRE regexps**: with the library PCRE2, all search functions of
  Lisp also take regexps in the syntax of Perl, with lookaround, named
  groups and Unicode properties.  In Lisp code they are written
  `#"\d+(?=px)"`, without doubled backslashes; `(pcre STRING)` makes one
  from a string.  PCRE2 compiles them to machine code: a search takes
  between half and a twentieth of the time of a regexp in Emacs syntax.
- **Read PCRE regexps in search commands**: `C-M-s`, `C-M-%`, `occur`,
  `flush-lines`, `highlight-regexp`, the RE Builder, the commands of Dired
  and Ibuffer that mark by regexp, `project-search` and similar commands
  take a regexp in the syntax of Perl, such as `(foo|bar)\d+`.  In the
  replacement for such a regexp, `\n` is a newline and `\t` a tab.  `M-s p`
  changes to Emacs syntax and back, and with `search-pcre` set to `nil`
  Emacs syntax is the default.
- **Read both arguments of 'query-replace' in one prompt with a preview**:
  `M-%`, `C-M-%`, `replace-string` and `replace-regexp` show what the
  matches will look like while you type, and the similar commands of project
  and Xref do this for the current buffer.  In the first four, `M-s` or `M-%`
  and a letter change how to search and replace, for example `M-% r` for a
  regexp or `M-% SPC` for the whole buffer, which is the default with
  `query-replace-whole-buffer`.  `M-% m` puts a cursor at each match instead of
  replacing.  The question for each match begins with its number, such as
  `2/5`.  With `query-replace-live` set to `nil` there is a prompt for each
  argument.
- **Don't skip a match after 'u' in 'query-replace-regexp'**: when matches
  touch each other, as those of `a\|b` in "abab", `u` and `U` do not leave out
  a later match, and going back with `^` over a replaced match does not ask
  about it again.
- **Use the right replacement after 'u' in 'query-replace-regexp'**: the
  matches that follow an undone one get a replacement with their own text and
  case.  With `<\&>`, they became copies of the undone match (bug#71819).  After
  replacing a "[" or a backslash, `u` does not signal an error.
- **Make 'u' after '^' undo the replacement in 'query-replace'**: after going
  back to a replaced match, `u` brings back its text.  It did nothing, and a `y`
  after it replaced the match a second time.  In a backward replacement, `^ ^`
  goes to the right position.
- **Don't lose text typed after 'C-w' in 'query-replace-regexp'**: when the
  next match touches the one that `C-w` deletes, the typed text is not a part of
  it, and `y` does not replace it.

## Editing and commands

- **Show the minibuffer in a child frame while completing**:
  `minibuffer-popup-mode` puts the minibuffer over the text, at the top, in
  the center or at the bottom of the window or the frame.  It works with
  Vertico, Icomplete, Consult and Embark, because it is the minibuffer itself.
  The commands of Windmove go to it and back.
  For other uses, `read-minibuffer-window-function` returns the minibuffer
  window in which to read.
- **Add notifications on macOS**: `ns-notifications-notify` posts to the
  Notification Center, with buttons, a reply field, an image and a sound, and
  calls a function when the user acts on a notification.  ERC uses it.
  `ns-notifications-show-buffer` makes such a function, which selects the
  window of a buffer.
- **Add multiple cursors**: `C->` and `C-<` add cursors at the next and
  previous match, `M-s m` at all matches and `C-<mouse-1>` where you click;
  `C-v` and `M-v` then go from one to the next.  The buffer menu moves from
  `C-<mouse-1>` to `C-S-<mouse-1>`.  `command-execute` runs a command at all
  cursors: hooks run once, questions are asked once, each cursor has its own
  kill ring, cursors that meet are merged, and one undo takes back a command
  everywhere.  With 1000 cursors, typing a character takes about 13 ms.
  Redisplay draws the other cursors at overlays with the property
  `secondary-cursor`.  They look like the main one and blink with it; the
  background of the face `secondary-cursor` gives them another color.  Text
  terminals show them in this face.
- **Let secondary cursors have their own colors**: the value of the overlay
  property `secondary-cursor` can be a face.  Its background is then the color
  of the cursor, which does not blink and looks the same in all windows.
  Packages can show the cursors of other people with it.
- **Honor SBEG..SEND in 'replace-region-contents' fallback**:
  with a SOURCE of the form `[SBUF SBEG SEND]`,
  `replace-region-contents` inserts only that range when the comparison
  times out, not the whole source buffer.
- **Fix two kinds of SOURCE in 'replace-region-contents'**:
  `replace-region-contents` works with a part of the same buffer, an
  indirect buffer of it, and a marker as the end of the part.
- **Fix 'buffer-line-statistics' for a line that contains the gap**:
  `buffer-line-statistics` counts all lines, wherever the gap is.
- **Fix text properties when a buffer becomes multibyte**:
  `set-buffer-multibyte` keeps text properties in place when one changes
  inside a multibyte character, and does not corrupt them.
- **Fix 'next-line' with 'track-eol' to a line with an ellipsis**:
  `next-line` stays at the end of the line when the next one ends in an
  ellipsis.
- **Fix byte positions after 'transpose-regions'**:
  text with characters of different byte length can be read and changed
  after `transpose-regions`.
- **Keep the region when a mouse drag ends on the mode line**:
  a drag that starts in the text and ends on the mode line keeps the text
  selected.
- **Don't move point out of a narrowed region in 'move-to-column'**:
  point stays inside the narrowing, also when text with a `display`
  property crosses its end, as when commenting a region with folds.
- **Fix errors of CC Mode with an open string outside the narrowing**:
  indenting a comment in a file with an unterminated string elsewhere does
  not signal an error and switch off the change hooks of the buffer.
- **Don't get stuck below a string in front of invisible text**: `C-p`
  gets past a code lens above an Org link or a Markdown heading with hidden
  markup (bug#82151).
- **Don't get stuck below a string that ends a wrapped line**: `C-p` moves
  up instead of saying "Beginning of buffer" when a screen line ends right
  after an overlay string or a `display` string (bug#79495).
- **Keep the column in lines that are wrapped between words**: with
  `visual-line-mode` in a window that is a whole number of characters wide,
  `C-n` and `C-p` went to the left edge from the character at which the line
  would break without it, and popups at that place were at the left edge.
- **Count a string at the start of a line in vertical motion**: `C-n`, `C-p` and
  other motion by screen lines could end one line too far up if a wrapped line
  starts with an overlay string and point is next to another one.
- **Keep 'window-end' inside the buffer below a long string**:
  `window-end` is not past the end of the buffer when the text ends in a
  string that goes on below the window, such as a suggestion.
- **Fix an error of Org with a fold at the beginning of the buffer**:
  cutting the visible line of a folded heading, drawer or block at the top
  of a file shows the hidden text.  It does not signal an error and switch
  off the change hooks of the buffer, which could make Org hang later.
- **Fix the keymap after a date prompt of Org without its calendar**:
  when the calendar is killed while `C-c .` asks for a date, the date is
  inserted, and no other buffer gets the keys of the calendar.
- **Set syntax properties again after an interruption**:
  strings and comments are still recognized after `C-g`, or a key typed
  while a completion package computes, stopped `syntax-propertize`.
- **Don't ignore a quit while C code computes syntax properties**:
  the first `C-g` stops `forward-sexp` and similar commands in a large
  buffer that is not highlighted yet.
- **Recognize a remapped mode that enables a minor mode**:
  a remapped major mode does not run twice in a file whose local variables
  specify a minor mode.
- **Don't fail at intangible text in a new window**:
  with point on text with the property `cursor-intangible` in a new window,
  Magit still highlights its sections.
- **Keep Eglot in sync after a change without 'after-change-functions'**:
  Eglot goes on to work after `M-u` on a word in capitals, a replacement with
  the same text, or `C-g` during `comment-region` (bug#82472).
- **Send the right text when a case change in Eglot makes a word longer**:
  the language server has the same text as the buffer after `M-u` on a word
  with "ß".
- **Eglot: find positions after a range past the end of the buffer**:
  when one diagnostic ends past the last line, as servers can report it,
  the ones after it are shown at their own places.
- **Report bugs on GitHub instead of to the GNU project**:
  `M-x report-emacs-bug` opens a new issue in the browser, with a
  description of the build.
- **Don't lose keys when 'while-no-input' is interrupted**:
  all keys arrive when they are typed quickly while code under
  `while-no-input` is busy, such as the preview of `query-replace` in a
  large buffer.
- **Keep the focus on a minibuffer frame during redisplay**:
  when a frame reads in the minibuffer of another frame, keys no longer go to
  the window behind it after the code of a mode line, tab bar or tool bar has
  selected a window for a moment.
- **Forget deleted frames in Winner mode**:
  `winner-mode` does not keep the window configurations of every frame that
  was deleted, such as those of `emacsclient`.
- **Keep the file watches of Eglot that the system allows**:
  a project with more directories than the system can watch, about 975 on macOS,
  has a language server.

## Text terminals

- **Show wide margins at their place on text terminals**:
  in a text terminal, a display margin that is wider than half the window is
  not cut off, and the cursor is on the text beside it.
- **Give the drag events of xt-mouse an event kind**:
  in a text terminal, a mouse drag that starts on a mode line or a
  window border runs the binding for that place, not the one for the
  text area.
- **Keep the button press across wheel events in xt-mouse**:
  in a text terminal, a mouse button that is released after the wheel
  was turned ends the drag that its press began, and sets the region,
  instead of being a new click at the place of the release.
- **Recognize a double click with motion reports in xt-mouse**:
  in a text terminal that reports the motion of the mouse, a double click
  works.
- **Return a drag event when it ends on a mode line in xt-mouse**:
  in a text terminal, a mouse drag from the text to the mode line, the
  menu bar or the tab bar does not set the mark.
- **Keep the data of rows beside a window that scrolls on a terminal**:
  when a terminal scrolls lines in one of two windows side by side, Emacs
  mixed up what it knows about the rows of the other window, apart from
  their text.  No wrong display is known without indent guides.
- **Truncate right-to-left lines by whole characters on terminals**:
  double-width characters at the edge of a right-to-left line do not shift
  the screen line of a terminal or crash Emacs.
- **Don't break a word before a double-width character on terminals**:
  `word-wrap` moves Chinese or Japanese text to the next line in the same
  way whether or not one column is left at the edge.
- **Find the column of a TAB below a double-width character at the edge**:
  on a terminal, `C-n` and popups do not end up one column off after a TAB
  if a Chinese or Japanese character did not fit on the screen line above.
- **Don't replace a kept line by one with the same text on a terminal**:
  when it scrolls lines, Emacs could take a line that stays as it is for
  another one with the same text.  No wrong display is known without indent
  guides.
- **Don't write half of a double-width character to a terminal**:
  text with double-width characters is intact after a menu over it is
  closed.

## macOS and GTK

- **PGTK: Return the focus from a child frame to its parent**:
  on Wayland, Emacs still receives keys after a child frame that had the
  focus was hidden, such as the popup of `diff-hl`, and
  `select-frame-set-input-focus` works for the parent.
- **Don't show invisible child frames on PGTK**:
  a child frame that a package makes invisible, to show it at its place later,
  does not appear at the corner of its parent frame before.
- **Don't allocate the glyphs of a frame again while it is deleted**:
  no event for the frame is handled between the two.
- **Free the surface of a deleted PGTK frame**:
  the memory for the content of a frame, more than a megabyte for a usual
  size, is freed with the frame.
- **Don't free the tooltip of a deleted PGTK frame twice**:
  Emacs could crash with `use-system-tooltips` nil.
- **Keep the changed regions of a parser in a narrowed buffer**:
  they could end after the narrowed region with tree-sitter parsers for a part
  of the buffer, as in `mhtml-ts-mode`.
- **Parse a narrowed buffer once for each redisplay**:
  typing in a narrowed buffer in a tree-sitter mode parsed the narrowed text
  and then the whole buffer: 160 ms for a key in `src/xdisp.c`, now 15 ms.
- **Fix errors in a narrowed code block of `markdown-ts-mode`**:
  `RET`, `TAB` and other commands work when the buffer is narrowed to a part of
  the block.
- **Fix an error after a command shortens a Markdown code block**:
  `M-q` in `markdown-ts-mode` in a comment of several lines, when the buffer
  ends with the block.
- **Don't let `cl-declaim` change how the next file is compiled**:
  after a file with `(safety 0)`, the byte compiler removed calls from later
  files whose only effect is an error, such as a check for an invalid regexp.
- **Fix an error of CC Mode in the file name of an include**:
  after "(" between the "<" and ">" of `#include <stdio.h>`, a C buffer lost its
  highlighting and its updates for Eglot.
- **Parse Python code once for a key with many cursors**:
  in `python-ts-mode`, each letter parsed the buffer once per cursor.  With 100
  cursors in a file of 1200 lines, a key takes 8 instead of 140 ms.
- **Remove Eglot's progress from the mode line when it has ended**:
  it stayed in windows that are not selected.
- **Indent Lisp code below unbalanced closing parentheses**:
  below a ")" too many, `TAB`, `RET`, `indent-region` and `C-M-q` removed the
  indentation or signaled an error.
- **Indent folded code as if it was not folded**: indenting a region or a
  line, also with `aggressive-indent-mode`, does not change the lines in a
  fold, and does not open the fold for that.  The indentation follows the
  text of the file and not what is displayed for it.
- **Comment the folded lines of a region**: `M-;` on a region that contains
  a fold comments the lines in the fold too.
- **Convert spaces and tabs in folded code as if it was not folded**:
  `whitespace-cleanup`, `tabify` and `untabify` do not shift lines in a fold.
- **Set the ranges of a new parser again when the narrowing changes**:
  tree-sitter could read the wrong text; a code block that was inserted into a
  narrowed `markdown-ts-mode` buffer had no colors.
- **Drop the ranges of a parser on both sides of a narrowed region**:
  with a region between two ranges, a tree-sitter parser got the one after it.
- **Highlight shell scripts with a here-document in a bracket**:
  a script that starts with `(cat <<EOF` had no colors.
- **Don't draw the end of a box inside of a box**: with truncated lines, a
  button or key below a line whose box is cut off at the right edge of the
  window got a vertical line after its first letter.
- **Keep a message when a window scrolls sideways**: a message of several lines
  was not shown when the same redisplay scrolled a window horizontally.
- **Redraw the mode line of a window that was selected for a moment**: a window
  that was displayed in `with-selected-window` kept the active mode line, as did
  the window of a prompt after `C-x o` to a third window.
- **Don't size all glyph matrices for the smallest font**: one word in a tiny
  font, such as the separator line in the help of `C-h m`, took hundreds of
  megabytes and made splitting a window several times slower, until Emacs
  exited.
- **Don't read after the last row of a window on a terminal**: redisplay looked
  for point behind the rows of a low window without a mode line, and Emacs
  could crash.
- **Don't fill rows twice when redisplay starts over**: with many low windows, a
  row could get several times the glyphs that fit into it, which overwrote
  other rows.  Emacs on a terminal could crash.
- **Don't crash when a timer selects a PGTK frame during its deletion**:
  a timer that runs while a frame is deleted can select or delete that frame.
- **NS: Load the names of all colors at startup**:
  `list-colors-display` and the completion of color names offer all
  colors, also if the machine that built Emacs could not provide them.
- **NS: Support 'toolkit-theme'**:
  on macOS, `toolkit-theme` tells whether the system is in dark mode, and
  `toolkit-theme-set-functions` is run at startup and when that changes.
  The names from emacs-plus, `ns-system-appearance` and
  `ns-system-appearance-change-functions`, are obsolete aliases.
- **NS: Add the frame parameter 'undecorated-round'**:
  a frame with this parameter has no title bar, but keeps its round
  corners.  It works like the one that Boris Buliga added to emacs-plus.
- **NS: Turn App Nap off by default**:
  macOS no longer slows Emacs and delays its timers while it is in the
  background.  To turn App Nap back on, run
  `defaults write org.gnu.Emacs NSAppSleepDisabled -bool NO` and restart
  Emacs.
- **Look up names in the background on macOS**:
  a slow or unreachable name server no longer blocks Emacs while it opens
  an asynchronous connection, as `url-retrieve` does.
- **Accept a decimal size in GTK-style font names**:
  a font name such as `Menlo 13.5` gives the size 13.5, not a font family
  of that name.

## Lisp

- **Restore the buffer in 'bidi-find-overridden-directionality'**:
  `bidi-find-overridden-directionality` leaves the current buffer alone.
- **Tell tree-sitter the right length of an inserted unibyte string**:
  a tree-sitter parser stays in step with the buffer after raw bytes are
  inserted from a unibyte string.
- **Give tree-sitter the right edit for text before the visible region**:
  nodes have the right positions after a long text is inserted before a part of
  the buffer to which it was narrowed earlier.
- **Set the ASCII values too in 'fillarray' on a char-table**:
  `fillarray` on a char-table sets the values of the ASCII characters too.
- **Signal 'excessive-lisp-nesting' from byte-code**:
  a deep recursion in byte-compiled code signals the documented error.
- **Remove duplicate nil elements in 'seq-uniq' with TESTFN**:
  `seq-uniq` with a test function keeps only one nil.
- **Skip only the undefined faces in 'face-attribute'**:
  `face-attribute` with an INHERIT list goes on after an undefined face.
- **Keep values in natively compiled code that checks a type twice**:
  natively compiled code does not lose the value of a variable whose type is
  checked twice.  An entry `(:source "FILE")` in `auth-sources` is that file,
  not the macOS keychain.

## Lisp threads

- **Let other threads run while a thread waits in 'call-process'**:
  `call-process` in a thread made with `make-thread` does not block the rest
  of Emacs.  Code that waits for many programs, such as the refresh of a
  Magit status buffer, can run in the background that way.  In the main
  thread nothing changes.
- **Let threads run on macOS while Emacs is idle**:
  Lisp threads go on while Emacs waits for input in a graphical session, and
  many busy ones do not keep the main thread from running.
- **Run timers in the main thread**:
  timers run there and not in any thread that waits, and one that a thread
  sets runs in time.  `with-timeout` works in threads, too.
- **Leave C-g to the main thread**:
  `C-g` ends what the user waits for, not a thread in the background.
- **Give each thread its own match data in filters**:
  a filter or a sentinel in one thread does not change the match data of
  another one.
- **Keep indirect buffers in step when the threads switch**:
  text that is inserted through an indirect buffer is not hidden in the base
  buffer when that is the current buffer of another thread.
- **Notice the end of a process that a thread started**:
  a thread that waits for its own process does not wait for ever.
- **Don't abort when another thread causes an error in one that waits**:
  a thread can kill the buffer in which the user is, or call `thread-signal`
  for a thread in `sit-for`, without aborting Emacs or disabling `C-g`.
- **Don't crash on C-g in a terminal while a thread runs**:
  Emacs on a text terminal survives `C-g` while a thread computes.
- **Don't end Emacs at SIGTERM while a thread runs Lisp**:
  an Emacs that is told to end finishes `kill-emacs-hook` first, instead of
  crashing or hanging.
- **Don't crash in the CPU profiler while a thread runs**:
  the profiler does not count the time of other threads.
- **Don't let garbage collection see a thread that is only half started**:
  it could read the bounds of the thread's stack too early.  No crash is known.
- **Don't hang on macOS when a signal interrupts the wait for input**:
  Emacs does not hang when threads run programs while it waits for input.
- **Redisplay only in the main thread on macOS**:
  Emacs does not crash when a thread calls `redisplay`; the main thread
  then does the redisplay.
- **Make and change windows only in the main thread on macOS**:
  `make-frame`, a dialog or a tooltip in another thread signals an error
  instead of ending Emacs.
- **PGTK: Don't hang when a thread waits for output**:
  on Wayland, making a frame does not hang Emacs while a thread waits.
- **X with GTK 3: Let threads wait while a menu is open**:
  closing a menu does not abort Emacs when a thread handled an error meanwhile.
- **Refresh the VC state in a thread after an automatic revert**:
  Auto Revert mode reverts the buffer at once and computes the version control
  state for the mode line in the background.  Emacs does not stop when another
  program changes many open files.  Remote files and symbolic links are
  refreshed as before.

## Documentation

- **Document the new features in the manuals**: the GPU backend has a manual
  of its own, `(gpu) Top`, and the Emacs manual a chapter on multiple cursors
  and sections on the popup of the minibuffer and on indent guides.  `C-h n`
  lists the new features.  GitHub Pages has the manuals of the branch
  [online](https://dakra.github.io/emacs-dmacs/).
- **Add a guide for users of GNU Emacs and of packages**:
  [GUIDE.md](GUIDE.md) says what is different at the first start and how to
  turn it off, and has the settings for those who come from a package such as
  `multiple-cursors` or `indent-bars`.  The instructions to install Emacs are
  in [INSTALL.md](INSTALL.md).
- **Add a sidebar and a search to the online manuals**: the pages show the
  chapters of the manual at the side, and `C-k`, on macOS `Cmd-k`, searches all
  manuals.
