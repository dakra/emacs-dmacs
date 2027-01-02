# emacs-dmacs

GNU Emacs with a set of patches, most of them written by an LLM.  They add
GPU rendering (Metal on macOS, OpenGL on GNU/Linux), new features, bug
fixes and speed-ups.

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/99880fc41d6eac4c796cbd29d932977ea9566142/demo.webp" width="800" alt="Three windows with round corners, tabs and a gap between them over a photo of the Earth: the cursor stretches from place to place, the selected window has a border and the others are dimmed, a buffer fades into another one, M-x completes in a translucent popup, and a shader for Ghostty lets the cursor leave a burning trail">

It is GNU Emacs otherwise, and works with your configuration and packages.
[GUIDE.md](GUIDE.md) says what is different at the first start, how to turn it
off, and how to move from a package to what is built in.  The clip has settings
like those under [Configuring](#configuring).

- **[Drawing with the GPU](#drawing-with-the-gpu):** cursor effects, borders,
  fades, round corners, translucent backgrounds, videos, box-drawing characters
  without gaps
- **[Multiple cursors](#multiple-cursors)**, also for yanking and undoing
- **[Perl-compatible regexps](#perl-compatible-regexps)** in searches and in Lisp code
- **[A preview for `query-replace`](#a-preview-for-query-replace)** while you type
- **[Completion in a popup](#completion-in-a-popup)**
- **[Indent guides](#indent-guides)**
- **[Narrow text](#narrow-text)** in a wide window
- **[Notifications on macOS](#notifications-on-macos)** with buttons and a reply field
- **[Shorter waits](#performance)** where GNU Emacs takes seconds
- **More than 100 fixes and speed-ups** in Emacs itself, over 20 of them for
  crashes and freezes and over 25 for wrong display.  For example, GNU
  Emacs can crash on a folded line in a buffer with non-ASCII text, and show
  wrong line numbers after `RET` or `C-k`.  [CHANGES.md](CHANGES.md) lists all
  changes.

## Installing

On macOS, with Homebrew:

```sh
brew install dakra/tap/emacs-dmacs
```

On GNU/Linux, install what your distribution needs to build its own Emacs, and
then:

```sh
git clone --depth 1 -b dmacs https://github.com/dakra/emacs-dmacs.git
cd emacs-dmacs
./autogen.sh
./configure --with-gpu --with-pgtk    # Wayland; for X11: --with-x-toolkit=gtk3
make -j$(nproc)
sudo make install
```

On NixOS, `nix run github:dakra/emacs-dmacs` tries it.  [INSTALL.md](INSTALL.md)
has the details, such as the packages for Debian, Ubuntu and Fedora.

## Configuring

The GPU effects, multiple cursors, the regexps and the preview for
`query-replace` are on from the start.  The popup, the indent guides and the
narrow text are modes that you turn on.  For example:

```elisp
(use-package gpu
  :custom
  (gpu-cursor-animation 'smear)       ; stretch from place to place
  (gpu-inactive-window-dim 0.3)       ; dim the other windows
  (gpu-window-gap 6)                  ; pixels between the windows
  (gpu-window-corner-radius 10)       ; round windows
  (gpu-background-image "~/pictures/earth.jpg"))

(use-package minibuffer-popup
  :hook (after-init . minibuffer-popup-mode)
  :custom
  (minibuffer-popup-position '(frame . center))
  (minibuffer-popup-parameters '((alpha-background . 0.5) ; translucent
                                 (ns-background-blur . 10)))) ; on macOS

(use-package indent-guides
  :hook (prog-mode yaml-ts-mode))

(use-package text-area-width
  :hook (((org-mode markdown-ts-mode) . text-area-width-mode)
         (text-area-width-mode . visual-line-mode))
  :custom
  (text-area-center t))
```

The guide has such a form [with all options of each
feature](GUIDE.md#the-options-of-each-feature) and their defaults.

## Drawing with the GPU

Emacs uses the GPU from the start.  By default, the cursor slides to a place
nearby and fades when it blinks, the selected window has a border and flashes
when you select it, popups, buttons and labels have round corners, and popups
and other buffers fade in.

`M-x gpu-set-cursor` tries other cursors, for example one that stretches from
place to place, and `M-x gpu-set-cursor-shader` runs the cursor shaders that
people write for the terminal [Ghostty](https://ghostty.org).  The manual
[shows all of them in motion](https://dakra.github.io/emacs-dmacs/gpu/Cursor-Styles.html).

Windows can have round corners and a gap between them, and there can be an
image behind the text, here [NASA's photo of the
Earth](https://www.nasa.gov/image-detail/fd02_for-pao/) from Artemis II.  A
face can choose the corners of its box, for example for [tabs like those of a
web browser](https://dakra.github.io/emacs-dmacs/gpu/Boxes-Around-Text.html):

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/749d6b45e24ddb8c879dd6ceac92528af6cc7609/labels-and-tabs.webp" width="800" alt="Two windows with round corners over a photo of the Earth: an Org file with round labels for the states, dates and tags, and C code, both below tabs like those of a web browser">

Backgrounds can be translucent behind opaque text, on macOS also blurred, and
video files play in a buffer.  Effects and videos run on while Lisp is busy:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/959661983a2973edbca7866b6a00e741f21f98c4/mac.webp" width="800" alt="An Emacs window whose background becomes translucent and then blurred, and a video in a buffer whose clock runs on while Emacs evaluates a Lisp function for three seconds">

Box-drawing characters join without gaps, whatever the font and the line
spacing.  A tree, a table and a QR code in the font Menlo with a
`line-spacing` of 0.2:

| GNU Emacs | emacs-dmacs |
| --- | --- |
| <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/caf8dc246e639ce146be202ec1e652741c9aaecf/box-gnu.png" width="400" alt="Vertical lines with gaps between the rows, and a QR code cut into stripes"> | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/8467b169b0207951ed385e3b5dba5ac1e36db9b7/box-dmacs.png" width="400" alt="The same text with continuous lines and a solid QR code"> |

[Options](GUIDE.md#the-gpu-effects) · [Manual](https://dakra.github.io/emacs-dmacs/gpu/)

## Multiple cursors

`C->` adds a cursor at the next match of the region or on the next line,
`M-s m` at all matches, and `C-<mouse-1>` where you click.  Then type, move,
kill, yank and undo as always.  Emacs decides which commands run at every
cursor and does not ask, and the cursors look and blink like the main one.

Here they turn six lines into CSS variables.  Then `M-s m` in the prompt of
`C-M-%` puts a cursor at each match of a regexp:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/d224a3207a811057c0ce420310ff16c9f3cb2d65/multi-cursor.webp" width="800" alt="Six cursors, one on each line, add two dashes, a colon and a semicolon to the lines, and after a search for the colors six cursors change them to upper case">

[Options](GUIDE.md#multiple-cursors)
· [Coming from `multiple-cursors` or `iedit`](GUIDE.md#multiple-cursors-and-iedit)
· [Manual](https://dakra.github.io/emacs-dmacs/emacs/Multiple-Cursors.html)
· [For packages](https://dakra.github.io/emacs-dmacs/elisp/Multiple-Cursors.html)

## Perl-compatible regexps

`C-M-s (foo|bar)\d+` works as in most other languages.  Commands that search
buffers for a regexp, such as `C-M-%` and `M-x occur`, read this syntax, which
the library [PCRE2](https://www.pcre.org) implements, and `M-s p` changes to
Emacs syntax and back.  Searching is 2 to 20 times as fast as with the regexps
of Emacs.

In Lisp code, `#"..."` is such a regexp, without doubled backslashes, and all
search functions accept it:

```elisp
(re-search-forward #"(?<key>\w+)\s*=\s*(\d+)(?=px)")
```

[Options, and which syntax is where](GUIDE.md#searching-and-replacing) · [Manual](https://dakra.github.io/emacs-dmacs/emacs/Regexp-Search.html)
· [In Lisp code](https://dakra.github.io/emacs-dmacs/elisp/PCRE-Regexps.html)

## A preview for query-replace

`M-%` and `C-M-%` read the text to replace and the replacement in one prompt,
and the buffer shows the result while you type:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/fa0873f0013a93fcc572b99ae2279a5ceea1de5b/query-replace.webp" width="800" alt="Typing a regexp with three groups highlights the dates in a Lisp list, typing the replacement shows each date with the year first next to the old one, and an exclamation mark replaces them all">

In the prompt, `M-%` and another key change how to search and replace: `M-% r`
makes the text a regexp, `M-% SPC` replaces in the whole buffer, and `M-% m`
puts a cursor at each match instead.

[Options](GUIDE.md#searching-and-replacing)
· [Coming from `visual-replace`, `anzu` or
`visual-regexp`](GUIDE.md#visual-replace-anzu-and-visual-regexp)
· [Manual](https://dakra.github.io/emacs-dmacs/emacs/Replacement-Prompt.html)

## Completion in a popup

`M-x minibuffer-popup-mode` shows the minibuffer in a popup over the text while
a command reads with completion.  It is the minibuffer itself, so Vertico,
Icomplete, Marginalia, Consult and Embark work in it as usual.  Each command
can have a position of its own, here `C-x b` at the top of the frame:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/bdb187b6f5217d0b0876e931e645d34b35a3d271/minibuffer-popup.webp" width="800" alt="M-x reads a command in a popup with round corners in the middle of Python code, with the candidates below the input, and C-x b does so at the top of the frame">

[Options](GUIDE.md#completion-in-a-popup)
· [Coming from `vertico-posframe` or
`mini-frame`](GUIDE.md#vertico-posframe-and-mini-frame)
· [Manual](https://dakra.github.io/emacs-dmacs/emacs/Completion-Popup.html)

## Indent guides

`M-x indent-guides-mode` shows a vertical line at each level of the
indentation, also on blank lines and with tabs.  The line at the level of point
stands out, and in tree-sitter modes the lines outside of the function,
statement or YAML block around point are dim:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/2782ea590b5dc8ccf57e34fcc4e6cce6074ce761/indent-guides.webp" width="800" alt="Vertical lines appear at the levels of the indentation in Python and YAML code, the line at the level of the cursor is brighter and those outside of its block are dim, and at the end each level has a color of its own">

[Options](GUIDE.md#indent-guides)
· [Coming from `indent-bars` or
`highlight-indent-guides`](GUIDE.md#indent-bars-and-highlight-indent-guides)
· [Manual](https://dakra.github.io/emacs-dmacs/emacs/Indent-Guides.html)

## Narrow text

`M-x text-area-width-mode` limits the text to a number of columns, at the left
of the window or in its middle.  With `visual-line-mode`, long lines wrap
between words there, which makes prose easier to read in a wide window.  The
number of columns stays the same when you enlarge the text:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/2be00f2943de69705d26ebc09170a0bb8bf0bad1/narrow-text.webp" width="800" alt="Three paragraphs that fill the window become narrower, move to the middle of the window, keep their line breaks when the text gets larger, and appear in two windows side by side">

[Options](GUIDE.md#narrow-text)
· [Coming from `visual-fill-column` or
`olivetti`](GUIDE.md#visual-fill-column-and-olivetti)
· [Manual](https://dakra.github.io/emacs-dmacs/emacs/Visual-Line-Mode.html)

## Notifications on macOS

`ns-notifications-notify` posts to the Notification Center, with buttons and a
field for a reply.  A click can bring back the buffer that it is about:

```elisp
(ns-notifications-notify
 :title "Build finished"
 :body "0 errors, 3 warnings"
 :on-action (ns-notifications-show-buffer))
```

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/a92fe18da23511085a219e108480ffbe56439d74/notification.png" width="344" alt="A notification of macOS with the icon of Emacs, the title Build finished and the text 0 errors, 3 warnings">

[Setting it up](GUIDE.md#notifications-on-macos)
· [Manual](https://dakra.github.io/emacs-dmacs/elisp/Desktop-Notifications.html)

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

## Documentation

- [GUIDE.md](GUIDE.md): coming from GNU Emacs, and from packages
- The manuals of [the GPU backend](https://dakra.github.io/emacs-dmacs/gpu/), [Emacs](https://dakra.github.io/emacs-dmacs/emacs/) and [Emacs
  Lisp](https://dakra.github.io/emacs-dmacs/elisp/), with the new features.  They are also in Emacs: `C-h i`
  lists them, and `C-h F` finds the description of a command.
- `C-h n` in Emacs: the new features in short
- [CHANGES.md](CHANGES.md): all changes, by topic
- [PERFORMANCE.md](PERFORMANCE.md): measurements

## Good to know

- emacs-dmacs follows the development version of GNU Emacs, currently 32.
- With `EMACS_GPU_DISABLE=1` in the environment, Emacs draws without the GPU.
- An LLM wrote most of the code in these patches.  GNU Emacs does not accept
  such code, so none of it is submitted there.
- `M-x report-emacs-bug` opens an issue here, not at the GNU project.
- The Metal backend began as a part of
  [emacs-gpu](https://github.com/tanrax/emacs-gpu) by Andros Fenollosa.
- The README of GNU Emacs is the file [README](README).
