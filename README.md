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
the effects for windows and popups are on, except the dimming.

A translucent and blurred background, and a video that keeps playing while
Lisp is busy, on macOS:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/959661983a2973edbca7866b6a00e741f21f98c4/mac.webp" width="800" alt="An Emacs window whose background becomes translucent and then blurred, and a video in a buffer whose clock runs on while Emacs evaluates a Lisp function for three seconds">

A tree, a table and a QR code in the font Menlo with a `line-spacing` of
0.2:

| GNU Emacs | emacs-dmacs |
| --- | --- |
| <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/caf8dc246e639ce146be202ec1e652741c9aaecf/box-gnu.png" width="400" alt="Vertical lines with gaps between the rows, and a QR code cut into stripes"> | <img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/8467b169b0207951ed385e3b5dba5ac1e36db9b7/box-dmacs.png" width="400" alt="The same text with continuous lines and a solid QR code"> |

## Documentation

The manuals in Emacs describe all of this: `C-h i` lists them, `C-h F` finds
the description of a command, and `C-h n` lists the new features.  They are
also online:

- [The GPU backend](https://dakra.github.io/emacs-dmacs/gpu/)
- [Emacs](https://dakra.github.io/emacs-dmacs/emacs/), with the other features
- [Emacs Lisp](https://dakra.github.io/emacs-dmacs/elisp/), for the authors of packages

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

`M-x gpu-status` shows whether Emacs uses the GPU, and the manual [what to do
if not](https://dakra.github.io/emacs-dmacs/gpu/Troubleshooting.html).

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

Emacs uses the backend from the start.  The options are in `M-x
customize-group RET gpu`.  For example:

```elisp
(with-eval-after-load 'gpu
  (setopt gpu-cursor-animation 'smear     ; 'block for no effect
          gpu-window-border-width 2       ; nil for no border
          gpu-window-border-color 'link   ; a face or a color name
          gpu-inactive-window-dim 0.15    ; nil for no dimming
          gpu-window-flash 0.4            ; nil for no flash
          gpu-child-frame-fade-in 0.1))   ; nil for no fade

;; Translucent background with opaque text, on macOS also blurred.
(add-to-list 'default-frame-alist '(alpha-background . 0.8))
(add-to-list 'default-frame-alist '(ns-background-blur . 20))
```

`M-x gpu-set-cursor` tries another cursor style, and `M-x
gpu-set-cursor-shader` a cursor shader for Ghostty.  The manual [shows all
styles in motion](https://dakra.github.io/emacs-dmacs/gpu/Cursor-Styles.html).

A background image, here with `gpu-background-image-opacity` at 0.5 and
[NASA's photo of the Earth](https://www.nasa.gov/image-detail/fd02_for-pao/)
from Artemis II:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/3e5222f338b01d375d3d436ffb6ca21f56b8c777/background-image.webp" width="800" alt="An Emacs window with Lisp code over a photo of the Earth, which the highlighted line and the mode line cover">

Video files open in a buffer that plays them, with the keys of mpv.  On
GNU/Linux that needs libmpv.

Manual: [The GPU Display Backend of Emacs](https://dakra.github.io/emacs-dmacs/gpu/), in Emacs `C-h i m GPU RET`.

## Multiple cursors

`C->` and `C-<` add a cursor at the next or previous match of the region, or on
the next or previous line.  `M-s m` adds them at all matches, and
`C-<mouse-1>` where you click.  Then edit as usual, and remove them with `C-g`.

Here they turn six lines into CSS variables.  Then `M-s m` in the prompt of
`C-M-%` puts a cursor at each match of a regexp:

<img src="https://gist.githubusercontent.com/dakra/d27f0b0756f7968c8d5211d2f8acc844/raw/d224a3207a811057c0ce420310ff16c9f3cb2d65/multi-cursor.webp" width="800" alt="Six cursors, one on each line, add two dashes, a colon and a semicolon to the lines, and after a search for the colors six cursors change them to upper case">

`C-S-<mouse-1>` opens the buffer menu that GNU Emacs has on `C-<mouse-1>`.
On macOS, `context-menu-mode` uses `C-<mouse-1>` for the context menu.

Manual: [Editing with Multiple Cursors](https://dakra.github.io/emacs-dmacs/emacs/Multiple-Cursors.html), also
for those who come from the package `multiple-cursors`, and [for
packages](https://dakra.github.io/emacs-dmacs/elisp/Multiple-Cursors.html).

## Regexps

Commands that read a regexp to search buffers with, such as `C-M-s`, `C-M-%`
and `occur`, take one in the syntax of Perl, which [PCRE2](https://www.pcre.org)
implements.  `M-s p` changes between PCRE and Emacs syntax while you type it,
and `(setopt search-pcre nil)` makes Emacs syntax the default.

In Lisp code, `#"..."` is a PCRE regexp.  Backslashes are not doubled in
it, and all search functions accept it:

```elisp
(re-search-forward #"(?<key>\w+)\s*=\s*(\d+)(?=px)")
(string-match (concat #"^\s*" (pcre-quote name) #"\b") line)
```

Regexps in user options and in the Lisp code of Emacs have Emacs syntax.
Another Emacs cannot read a file with `#"..."` in it.

Manual: [the differences for users](https://dakra.github.io/emacs-dmacs/emacs/Regexp-Search.html) and [for Lisp
code](https://dakra.github.io/emacs-dmacs/elisp/PCRE-Regexps.html).

## Search and replace

`M-%`, `C-M-%`, `replace-string` and `replace-regexp` read the text to
replace and the replacement in one prompt, and the buffer shows what the
matches will look like.  In the prompt, `M-%` and another key change how to
search and replace: `M-% r` makes the text a regexp, `M-% SPC` replaces in the
whole buffer, and `M-% m` puts a cursor at each match instead.
`(setopt query-replace-live nil)` brings back a prompt for each of the two.

Manual: [The Prompt of the Replacement
Commands](https://dakra.github.io/emacs-dmacs/emacs/Replacement-Prompt.html).

## Minibuffer in a popup

With `minibuffer-popup-mode`, a command that reads with completion does so in
a child frame over the text.  The minibuffer itself is there, so Vertico,
Icomplete, Marginalia, Consult and Embark work as usual.  To see `M-x` in the
middle of the frame, at 80% of its width:

```elisp
(setopt minibuffer-popup-commands
        '((execute-extended-command (frame . center) 0.8)))
(minibuffer-popup-mode)
```

Manual: [Completing in a Popup](https://dakra.github.io/emacs-dmacs/emacs/Completion-Popup.html).

## Notifications

On macOS, `ns-notifications-notify` posts to the Notification Center, with
buttons and a field for a reply, and ERC uses it.  It works like
`notifications-notify` on GNU/Linux:

```elisp
(ns-notifications-notify
 :title "Build finished"
 :on-action (ns-notifications-show-buffer))   ; a click shows this buffer
```

macOS asks once whether Emacs may show notifications.  Emacs has to run from
its app and have a graphical frame, which a daemon gets with the first
`emacsclient -c`.

Manual: [Desktop Notifications](https://dakra.github.io/emacs-dmacs/elisp/Desktop-Notifications.html).

## Narrow text

`text-area-width-mode` limits the text of a buffer to `fill-column` columns and
the rest of the window stays empty.  With `visual-line-mode`, long lines wrap
between words there:

```elisp
(setq-default text-area-center t)         ; in the middle of the window
(add-hook 'text-mode-hook #'visual-line-mode)
(add-hook 'text-mode-hook #'text-area-width-mode)
```

Manual: [Visual Line Mode](https://dakra.github.io/emacs-dmacs/emacs/Visual-Line-Mode.html).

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

Manual: [Indent Guides](https://dakra.github.io/emacs-dmacs/emacs/Indent-Guides.html), with the options for
colors, dashes, brackets and the block around point.
