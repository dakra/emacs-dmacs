# emacs-dmacs

GNU Emacs with a set of patches, most of them written by an LLM.  They add
GPU rendering (Metal on macOS, OpenGL on GNU/Linux), new features, bug
fixes and speed-ups.

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/e8416d1790515b2cab930a1f5b8aba5fa7bfa92d/demo.webp" width="800" alt="A cursor that stretches between two places, a burning cursor trail from a Ghostty shader, and two windows of which the selected one has a border and the other one is dimmed">

Replacing with a Perl-compatible regexp, with a preview while you type:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/fa0873f0013a93fcc572b99ae2279a5ceea1de5b/query-replace.webp" width="800" alt="Typing a regexp with three groups highlights the dates in a Lisp list, typing the replacement shows each date with the year first next to the old one, and an exclamation mark replaces them all">

- **Cursor effects:** a cursor that slides along as you type, one that
  stretches from place to place, several others, and cursor shaders written
  for the terminal [Ghostty](https://ghostty.org).
- **Windows and popups:** a border around the selected window, a flash
  when another window is selected, dimming of the others, a cross-fade when
  a window shows another buffer, and popups that fade in.
- **Translucent backgrounds** behind opaque text, on macOS also blurred.
- **A background image** behind the text.
- **Videos** that play in a buffer.
- **Box-drawing characters** that join without gaps.
- **Shorter waits** for some commands that take seconds in GNU Emacs, see
  [Performance](#performance).
- **Multiple cursors** that are part of the command loop and of redisplay:
  edits, motion, kill ring and undo work at all of them, and they look and
  blink like the main one.  See [Multiple cursors](#multiple-cursors).
- **Perl-compatible regexps** (PCRE), 2 to 20 times as fast as those of
  Emacs: `C-M-s (foo|bar)\d+`, and `#"(foo|bar)\d+"` in Lisp code.  See
  [Regexps](#regexps).
- **A preview in `query-replace`**: `M-%` shows the result while you type,
  see [Search and replace](#search-and-replace).
- **Completion in a popup**: `M-x minibuffer-popup-mode` shows the minibuffer
  over the text, also with Vertico, see
  [Minibuffer in a popup](#minibuffer-in-a-popup).
- **Notifications of macOS** with buttons and a reply field, from
  `ns-notifications-notify`, see [Notifications](#notifications).
- **Text that wraps at a column** instead of the window edge, also centered:
  `M-x text-area-width-mode`, see [Narrow text](#narrow-text).
- **Indent guides** that redisplay draws, also on blank lines and with
  tabs: `M-x indent-guides-mode`, see [Indent guides](#indent-guides).
- **More than 100 fixes and speed-ups** in Emacs itself, over 20 of them for
  crashes and freezes and over 25 for wrong display.  For example, GNU
  Emacs can crash on a folded line in a buffer with non-ASCII text, show
  wrong line numbers after `RET` or `C-k`, and repeat code lenses after
  scrolling.
  [CHANGES.md](CHANGES.md) lists all changes.

By default, the cursor slides to a place nearby, a blinking cursor fades, and
the effects for windows and popups are on, except the dimming.  [Using the GPU
backend](#using-the-gpu-backend) describes the options for all effects.

A translucent and blurred background, and a video that keeps playing while
Lisp is busy, on macOS:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/959661983a2973edbca7866b6a00e741f21f98c4/mac.webp" width="800" alt="An Emacs window whose background becomes translucent and then blurred, and a video in a buffer whose clock runs on while Emacs evaluates a Lisp function for three seconds">

A tree, a table and a QR code in the font Menlo with a `line-spacing` of
0.2:

| GNU Emacs | emacs-dmacs |
| --- | --- |
| <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/caf8dc246e639ce146be202ec1e652741c9aaecf/box-gnu.png" width="400" alt="Vertical lines with gaps between the rows, and a QR code cut into stripes"> | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/8467b169b0207951ed385e3b5dba5ac1e36db9b7/box-dmacs.png" width="400" alt="The same text with continuous lines and a solid QR code"> |

## Performance

Some waits, in seconds, on a Mac with an M4 Max:

| | GNU Emacs | emacs-dmacs |
| --- | ---: | ---: |
| Format 13 KB of XML that is all on one line, in `nxml-mode` | 88 | **2.8** |
| Scroll through a TOML file with a table of 800 entries | 7.3 | **0.02** |
| Type a character in that table | 0.43 | **0.001** |
| Highlight the changed words in a diff with 181 hunks | 0.25 | **0.01** |
| Type a character in a Markdown list of 5,000 items | 0.05 | **0.004** |

These are the worst cases found so far; most commands take about as long as
in GNU Emacs.  Drawing with the GPU makes scrolling by a line in a large
window twice as fast on macOS and almost four times as fast on Wayland.
[PERFORMANCE.md](PERFORMANCE.md) has the times of everyday operations and
describes how they were measured.

## Installing

### macOS

```sh
brew install dakra/tap/emacs-dmacs
```

This builds Emacs, which takes about ten minutes.  Another Emacs from
Homebrew has to be unlinked first, for example with `brew unlink emacs`.
To have the apps in Finder and Spotlight, and to start Emacs as a daemon at
login:

```sh
ln -s "$(brew --prefix emacs-dmacs)"/Emacs*.app /Applications
brew services start emacs-dmacs
```

To build it without Homebrew:

```sh
./autogen.sh
./configure --with-ns
make
make install    # creates nextstep/Emacs.app
```

### GNU/Linux

Install Git and what your distribution needs to build its own Emacs.  On
Debian and Ubuntu:

```sh
sudo sed -i 's/^Types: deb$/Types: deb deb-src/' /etc/apt/sources.list.d/*.sources
sudo apt update
sudo apt install git
sudo apt build-dep emacs
```

On Fedora:

```sh
sudo dnf install git 'dnf-command(builddep)'
sudo dnf builddep emacs
```

Then build and install it:

```sh
git clone --depth 1 -b dmacs https://github.com/dakra/emacs-dmacs.git
cd emacs-dmacs
./autogen.sh
./configure --with-pgtk    # Wayland
make -j$(nproc)
sudo make install
```

For X11, configure it with `--with-x-toolkit=gtk3`; on Debian and Ubuntu
that also needs the package `libxcb-present-dev`.

The GPU backend needs EGL 1.5 and OpenGL ES 3, with PGTK also
`wayland-egl` and `wayland-client`, and on X11 `xcb`, `xcb-present` and an
EGL driver that offers `EGL_EXT_platform_xcb`.  If a library is missing,
`configure` prints a warning and leaves the backend out; with `--with-gpu`
it stops with an error instead.  `--without-gpu` always leaves it out.

Emacs uses the stock renderer when the only OpenGL driver is a software
one; set `EMACS_GPU_SOFTWARE=1` to draw with that.  Tooltips always use
the stock renderer.  After a reset of the GPU the frames use the stock
renderer; `M-x gpu-enable` makes the selected one use the backend again.

PCRE regexps need PCRE2 10.36 or later, in the package `libpcre2-dev` or
`pcre2-devel`.  `configure` prints a warning if it is missing.

Playing videos needs `libmpv.so.2`, at run time only.  Some systems have
it in the package of mpv, others in one of its own, such as `libmpv2`.

### Nix

The repository is a flake for GNU/Linux.  To try it:

```sh
nix run github:dakra/emacs-dmacs
```

To install it on NixOS, add it to the inputs of your flake:

```nix
dmacs = {
  url = "github:dakra/emacs-dmacs";
  inputs.nixpkgs.follows = "nixpkgs";
};
```

and the package to `environment.systemPackages`:

```nix
inputs.dmacs.packages.${pkgs.stdenv.hostPlatform.system}.default
```

The default package is for Wayland, `emacs-gtk3` is for X11.  With
`default.pkgs.withPackages (epkgs: [ epkgs.magit ])` Emacs comes with
packages from nixpkgs.  Nix builds Emacs on your machine.

To stay on a release, add its tag to the address:
`github:dakra/emacs-dmacs/TAG`.

On other distributions, programs from Nix do not find the driver of the GPU,
and Emacs uses the stock renderer.  [Home Manager](https://nix-community.github.io/home-manager/usage/gpu-non-nixos.html) can set that up.

## Good to know

- emacs-dmacs follows the development version of GNU Emacs, currently 32.
- The branch `dmacs` is rebased onto GNU Emacs `master` from time to time.
  To update a clone, use `git fetch --depth 1 origin dmacs` and `git reset
  --hard FETCH_HEAD`.  Releases are tags that do not change.
- With `EMACS_GPU_DISABLE=1` in the environment, Emacs draws without the
  GPU.
- An LLM wrote most of the code in these patches.  GNU Emacs does not accept
  such code, so none of it is submitted there.
- `M-x report-emacs-bug` opens an issue here, not at the GNU project.
- The Metal backend began as a part of
  [emacs-gpu](https://github.com/tanrax/emacs-gpu) by Andros Fenollosa.
- The README of GNU Emacs is the file [README](README).

## Using the GPU backend

The backend is enabled at startup.  Set the environment variable
`EMACS_GPU_DISABLE=1` to start with the stock renderer; on macOS,
translucent backgrounds are only available with the GPU backend.

`M-x gpu-status` shows the current state.  The options are described
below and in `M-x customize-group RET gpu`.  The frame parameters that
start with `ns-` only have an effect with Metal.  For example:

```elisp
(with-eval-after-load 'gpu
  (setopt gpu-cursor-animation 'smear     ; 'block for no effect
          gpu-window-border-width 2       ; nil for no border
          gpu-window-border-color 'link   ; a face or a color name
          gpu-inactive-window-dim 0.15    ; nil for no dimming
          gpu-window-flash 0.4            ; nil for no flash
          gpu-child-frame-fade-in 0.1))   ; nil for no fade

;; Translucent, blurred background with opaque text.
(add-to-list 'default-frame-alist '(alpha-background . 0.8))
(add-to-list 'default-frame-alist '(ns-background-blur . 20))
```

A background image, here with `gpu-background-image-opacity` at 0.5 and
[NASA's photo of the Earth](https://www.nasa.gov/image-detail/fd02_for-pao/)
from Artemis II:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/3e5222f338b01d375d3d436ffb6ca21f56b8c777/background-image.webp" width="800" alt="An Emacs window with Lisp code over a photo of the Earth, which the highlighted line and the mode line cover">

`M-x gpu-latency-report` starts recording how long presents take to
reach the screen; call it again to see the numbers since the last
report and a count of the presents by cause.  The times of the graphics
processor are only known with Metal.

### Options

Set these with `setopt` or Customize, which apply a change at once unless
noted otherwise.  Durations are in seconds, opacities go from 0.0 to 1.0.

Cursor:

| Option | Default | Description |
| --- | --- | --- |
| `gpu-cursor-animation` | `smooth` | Cursor style, see the list below. |
| `gpu-cursor-smear-duration` | `0.12` | Time the `smear` cursor takes to reach its new cell.  Moves of less than 100 pixels take less, down to half.  0 turns the smear off. |
| `gpu-trail-length` | `20` | Number of positions in the trail of the `torpedo` cursor, 1 to 40.  A change takes effect after `M-x gpu-enable`. |
| `gpu-cursor-shader` | `nil` | File with the shader that draws the effect of the `shader` cursor, see below. |
| `gpu-cursor-shader-duration` | `0.5` | Time the shader runs after a cursor move, at most 60. |
| `gpu-cursor-shader-margin` | `150` | Pixels around the old and the new place of the cursor that the shader can change, nil for the whole frame. |
| `gpu-cursor-blink-fade` | `0.2` | Time the cursor of `blink-cursor-mode` takes to appear and to disappear, nil for no fade. |
| `gpu-cursor-effects-while-typing` | `t` | Whether the cursor effects also play after typing and editing commands; `spring` always does.  While an effect runs, new text can take one refresh of the display longer to show. |
| `gpu-cursor-typing-commands` | `self-insert-command`, `newline`, `yank`, ... | The commands that count as typing.  A command whose symbol has a non-nil `gpu-typing-command` property counts too. |
| `gpu-animations-enabled` | `t` | Whether the cursor is drawn by the animation layer.  If nil, it is a plain cursor without effects.  `M-x gpu-toggle-animations` switches it. |

The values of `gpu-cursor-animation`, which `M-x gpu-set-cursor` also
offers:

- `block`: the cursor of `cursor-type`, without an effect
- `hollow`: an outlined box
- `beam`: a thin vertical bar

These ones move, here all with the same commands:

| Style | Description | |
| --- | --- | --- |
| `smooth` | Slides to a new place in the same window that is on the same line or on the one above or below.  Moves at once to any other place. | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/2296d57a5fabc46d76740bb572ca74c494c380f4/cursor-smooth.webp" width="320" alt="The smooth cursor"> |
| `spring` | Glides to the new position. | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/eaf691fee6348bf300688234d0de9c68fb396498/cursor-spring.webp" width="320" alt="The spring cursor"> |
| `smear` | Stretches from the old cell into the new one. | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/31989849b6ced116096626a3faba76435ea96cfe/cursor-smear.webp" width="320" alt="The smear cursor"> |
| `torpedo` | Leaves a trail of past positions. | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/f86699d324685fd68a1bbc62fdd319111a04f67d/cursor-torpedo.webp" width="320" alt="The torpedo cursor"> |
| `sonicboom` | An expanding ring where the cursor lands after a jump. | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/1630e3606cf690cf417ba2d0e43040b0591c4dbe/cursor-sonicboom.webp" width="320" alt="The sonicboom cursor"> |
| `ripple` | Three expanding rings where the cursor lands after a jump. | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/5c2342aa7335b724928c36aacece8d36e80396b8/cursor-ripple.webp" width="320" alt="The ripple cursor"> |
| `pixiedust` | A burst of particles where the cursor lands after a jump. | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/01262ca3c5d19659a39f31249585d928fb53efc3/cursor-pixiedust.webp" width="320" alt="The pixiedust cursor"> |
| `shader` | The effect of the shader in `gpu-cursor-shader`, here `cursor_blaze.glsl`. | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/ace450c5eb03ba79cfc2ce6bdebca33080764142/cursor-shader.webp" width="320" alt="The shader cursor"> |

#### Cursor shaders

`M-x gpu-set-cursor-shader` asks for a shader file and uses it for this
session.  In the init file:

```elisp
(with-eval-after-load 'gpu
  (setopt gpu-cursor-shader "~/shaders/cursor_blaze.glsl"
          gpu-cursor-animation 'shader))
```

The files have the format of the option `custom-shader` of the terminal
[Ghostty](https://ghostty.org/docs/config/reference#custom-shader).
Collections with cursor effects are
[ghostty-shader-playground](https://github.com/KroneCorylus/ghostty-shader-playground)
and
[ghostty-cursor-shaders](https://github.com/sahaj-b/ghostty-cursor-shaders).
Loading a shader needs the programs `glslang` and `spirv-cross`, which are
packages of these names in Homebrew and Arch Linux.

A shader runs only for `gpu-cursor-shader-duration` after a cursor move,
so shaders that change the whole screen all the time, such as a CRT
effect, are not useful here.  While one runs, new text can take one
refresh of the display longer to show.

Windows and frames:

| Option | Default | Description |
| --- | --- | --- |
| `gpu-window-border-width` | `2` | Width in pixels of the border around the selected window, nil for none. |
| `gpu-window-border-color` | `link` | Color of that border: a color name, or a face whose foreground is used. |
| `gpu-inactive-window-dim` | `nil` | Opacity of the overlay that dims the windows other than the selected one, nil for none. |
| `gpu-inactive-window-dim-color` | `nil` | Color of that overlay, nil for the frame's background color. |
| `gpu-window-flash` | `0.4` | Time a window flashes when it becomes the selected one, at most 2, nil for no flash. |
| `gpu-window-flash-opacity` | `0.1` | Opacity the flash starts with. |
| `gpu-child-frame-fade-in` | `0.1` | Time a child frame takes to fade in when it is shown, at most 2, nil for no fade.  On macOS the fade runs only while Emacs is idle: a child frame shown before a long computation appears after it. |
| `gpu-buffer-transitions` | `t` | Whether the old contents fade out when a window shows another buffer. |
| `gpu-buffer-transition-duration` | `0.15` | Time that cross-fade takes. |
| `gpu-background-image` | `nil` | Image file to show behind the text, nil for none.  It is scaled to fill the frame and does not scroll. |
| `gpu-background-image-opacity` | `0.3` | How strongly the image covers the background color, above 0.0. |

The border, the dimming and the flash appear only in the frame that has
the input focus.

The background image shows through the default background and the fringes.
Other background colors, such as those of the mode line and the region,
cover it, and so does a buffer with a default background of its own.
Child frames do not show it.  A frame with an image is opaque, whatever its
`alpha-background` is.  On X11, child frames do not fade in while there is
an image, and a display without an alpha channel cannot show one.

Text:

| Option | Default | Description |
| --- | --- | --- |
| `gpu-builtin-box-drawing` | `t` | Whether the backend draws box-drawing characters, block elements, braille patterns and powerline separators itself.  If nil, they come from the font. |

Video files open in `gpu-video-mode`, which plays them in the buffer.  On
GNU/Linux that needs libmpv.

| Option | Default | Description |
| --- | --- | --- |
| `gpu-video-file-extensions` | `("mp4" "mov" "m4v" "3gp")`, on GNU/Linux also `"mkv"`, `"webm"` and others | Extensions of the files to open in that mode.  Call `gpu-video-register-auto-mode` after a change. |
| `gpu-video-controls-inside` | `nil` | Whether the button, the times and the progress bar cover the bottom of the video, while it is paused and for a few seconds after a command or a movement of the mouse.  If nil, they are in a line below it. |
| `gpu-video-seek-step` | `5` | Seconds that the left and right arrow keys jump. |
| `gpu-video-seek-long-step` | `60` | Seconds that the up and down arrow keys jump. |

`gpu-enable-on-startup` is set to t at startup, after the init file, so
it cannot be used to turn the backend off; use `EMACS_GPU_DISABLE` for
that.

### Frame parameters

| Parameter | Description |
| --- | --- |
| `alpha-background` | Opacity of the backgrounds, 0.0 to 1.0.  Text stays opaque. |
| `ns-background-blur` | Radius of the blur applied to what shows through a translucent background. |
| `ns-alpha-elements` | The backgrounds that become translucent, a symbol or a list of symbols: `ns-alpha-default` (the frame background and text in the default face), `ns-alpha-glyphs` (the backgrounds of other faces), `ns-alpha-fringe` (fringes and internal borders) or `ns-alpha-all`.  When unset, all of them. |

## Multiple cursors

Here they turn six lines into CSS variables.  Then `M-s m` in the prompt of
`C-M-%` puts a cursor at each match of a regexp, see [Search and
replace](#search-and-replace):

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/d224a3207a811057c0ce420310ff16c9f3cb2d65/multi-cursor.webp" width="800" alt="Six cursors, one on each line, add two dashes, a colon and a semicolon to the lines, and after a search for the colors six cursors change them to upper case">

| Key | Action |
|---|---|
| `C->`, `C-<` | Add a cursor at the next or previous match of the region, or on the next or previous line. |
| `M-S-<down>`, `M-S-<up>` | The same; text terminals often cannot send `C->`. |
| `M-s m` | Add cursors at all matches of the region or the symbol at point, first in the current defun and then in the buffer. |
| `C-<mouse-1>` | Add a cursor where you click, or remove the one there.  The buffer menu of GNU Emacs is on `C-S-<mouse-1>`.  On macOS, `context-menu-mode` uses this click for the context menu. |

While there are several cursors:

| Key | Action |
|---|---|
| `C-.`, `C-,` | Skip the outermost match, or remove its cursor, in the direction in which you last added one. |
| `C-v`, `M-v` | Go to the next or previous cursor.  `C-,` then removes the one you are at and goes on to the next. |
| `C-g` | Deactivate the regions, and then remove the other cursors.  If they have killed different texts, `C-x r y` inserts these below each other. |

To give the other cursors their own color:

```elisp
(set-face-background 'secondary-cursor "orange")
```

Commands without a key:

- `multi-cursor-mark-more` adds, skips and removes cursors with the arrow
  keys.
- `multi-cursor-mark-next-symbol` and `multi-cursor-mark-previous-symbol` add
  a cursor at the next place where the symbol at point is a whole symbol.
- `multi-cursor-mark-all` adds cursors at all matches in the buffer, and
  `multi-cursor-edit-lines` on each line of the region.
- `multi-cursor-align`, `multi-cursor-insert-numbers`,
  `multi-cursor-insert-letters`, `multi-cursor-reverse-regions`,
  `multi-cursor-sort-regions` and `multi-cursor-hide-unmatched-lines-mode`
  work on the cursors there are.

A command that asks something asks once.  Commands that change neither text
nor point run once; list those that should run at all cursors in
`multi-cursor-commands-for-all`, and those that should not in
`multi-cursor-commands-once`:

```elisp
(setopt multi-cursor-commands-for-all '(eval-last-sexp))
```

The node `(elisp) Multiple Cursors` in the manual describes what packages
can do to support them.

## Search and replace

`M-%`, `C-M-%`, `replace-string` and `replace-regexp` read the text to
replace and the replacement in one prompt, and the buffer shows what the
matches will look like.  `RET` or `TAB` goes on to the replacement, `C-s` and
`C-r` select a match.  `M-%` followed by one of these keys changes how to
search and replace; `M-s` does the same, however the prompt was opened:

| Key | Changes |
| --- | --- |
| `r`, `p` | Regexp, syntax of the regexp (PCRE or Emacs) |
| `w`, `c`, `l` | Whole words, case, whether a space matches any whitespace |
| `d`, `SPC` | Direction, whole buffer |
| `q` | Ask about each match, or replace all |
| `a` | Start at the selected match and ask from there |
| `m` | Put a cursor at each match instead of replacing (see [Multiple cursors](#multiple-cursors)) |

`(setopt query-replace-live nil)` brings back a prompt for each of the two,
and `query-replace-show-preview` says what the preview looks like.

## Minibuffer in a popup

With `minibuffer-popup-mode`, a command that reads with completion does so in
a child frame over the text.  The minibuffer itself is there, so Vertico,
Icomplete, Marginalia, Consult and Embark work as usual.  By default, the
popup is at the bottom of the selected window.  To see `M-x` in the middle of
the frame, at 80% of its width, and translucent popups:

```elisp
(setq minibuffer-popup-commands
      '((execute-extended-command (frame . center) 0.8)))
(setopt minibuffer-popup-parameters
        '((left-fringe . 4) (right-fringe . 4) (alpha-background . 70)))
(minibuffer-popup-mode)
```

A command without a position in this list, such as `(find-file)`, uses the
ordinary minibuffer.  Text terminals do so for all commands.

## Notifications

On macOS, `ns-notifications-notify` posts to the Notification Center, and ERC
uses it.  It works like `notifications-notify` on GNU/Linux, and `:reply` adds
a field to answer in:

```elisp
(ns-notifications-notify
 :title "Build finished"
 :body "Install it?"
 :actions '("install" "Install" "later" "Later")
 :reply "Answer..."
 :on-action (lambda (_id key) (message "Action: %s" key))
 :on-reply (lambda (_id text) (message "Reply: %s" text)))
```

With `:on-action (ns-notifications-show-buffer)`, a click on the notification
goes to the buffer that was current when it was posted.

macOS asks once whether Emacs may show notifications.  Emacs has to run from
its app and have a graphical frame, which a daemon gets with the first
`emacsclient -c`.

## Narrow text

`text-area-width-mode` limits the text of a buffer to `fill-column` columns and
the rest of the window stays empty.  With `visual-line-mode`, long lines wrap
between words there.  The width follows the size of the text and leaves line
numbers out.  A line marks the right edge of the text, unless
`text-area-border` is `nil`.  For all text modes, 80 columns wide and centered,
with a line on both sides:

```elisp
(setq-default text-area-center t
              text-area-border 'both)
(add-hook 'text-mode-hook
          (lambda ()
            (setq text-area-width 80)     ; without this line: `fill-column'
            (visual-line-mode)
            (text-area-width-mode)))
```

## Indent guides

`indent-guides-mode` shows a vertical line at each level of the indentation.
The line at the level of point stands out, and in tree-sitter modes the lines
outside of the function, statement or YAML block around point are dim.  Moving,
typing and scrolling take about as long as without the mode.

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/2782ea590b5dc8ccf57e34fcc4e6cce6074ce761/indent-guides.webp" width="800" alt="Vertical lines appear at the levels of the indentation in Python and YAML code, the line at the level of the cursor is brighter and those outside of its block are dim, and at the end each level has a color of its own">

```elisp
(add-hook 'prog-mode-hook #'indent-guides-mode)
(add-hook 'yaml-ts-mode-hook #'indent-guides-mode)
```

Examples of what the init file can change:

```elisp
(setopt indent-guides-highlight 'block    ; only the block around point, or nil
        indent-guides-scope-only t        ; hide what is dim
        indent-guides-dashed nil)         ; solid lines
;; What is dim: a color between the background and that of the other guides.
(custom-set-faces
 '(indent-guide-outside ((((type graphic)) :background "gray20")
                         (t :foreground "gray30"))))
;; One level for nested brackets, for languages without code in brackets.
(add-hook 'python-base-mode-hook
          (lambda ()
            (setq-local indent-guides-flat-brackets '(?\( ?\[ ?\{))))
(require 'indent-guides)                  ; nothing dim in YAML
(add-to-list 'indent-guides-scope-nodes '(yaml))
;; A color for each level.
(setopt indent-guides-depth-faces '(error warning success link))
```

The mode finds the number of columns of a level in the variables of the major
mode; the buffer-local variable `indent-guides` overrides it.  Without a
background, the faces `indent-guide`, `indent-guide-current` and
`indent-guide-outside` get their colors from the theme.

## Regexps

Commands that read a regexp to search buffers with take one in the syntax
of Perl, which [PCRE2](https://www.pcre.org) implements: Isearch
(`C-M-s`), `query-replace-regexp` (`C-M-%`), `occur`, `flush-lines`,
`highlight-regexp`, the RE Builder, the commands of Dired and Ibuffer that
mark by regexp, `project-search` and others.  Commands that pass the regexp
to another program, such as `project-find-regexp`, do not.

- `M-s p` changes between PCRE and Emacs syntax, during a search and while
  you type a regexp in the minibuffer.
- `(setopt search-pcre nil)` makes Emacs syntax the default.
- In the replacement text, `\1` and `\&` stand for a group and the match, as
  always in Emacs.

In Lisp code, `#"..."` is a PCRE regexp.  Backslashes are not doubled in
it, and all search functions accept it:

```elisp
(re-search-forward #"(?<key>\w+)\s*=\s*(\d+)(?=px)")
(string-match (concat #"^\s*" (pcre-quote name) #"\b") line)
```

Regexps in user options and in the Lisp code of Emacs have Emacs syntax.
Another Emacs cannot read a file with `#"..."` in it.  The manual has the
details, in the node `(elisp) PCRE Regexps`.
