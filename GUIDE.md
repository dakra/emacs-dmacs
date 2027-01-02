# Coming from GNU Emacs

emacs-dmacs is GNU Emacs with more built in.  This guide says what is
different when you start it for the first time, how to turn that off, and how
to move from a package to the feature that takes its place.  The last part has
a `use-package` form with the options of each feature.  The manuals have the
details; the links lead there.

- [What is different at the first start](#what-is-different-at-the-first-start)
- [Why these features are built in](#why-these-features-are-built-in)
- [Coming from a package](#coming-from-a-package)
  - [multiple-cursors and iedit](#multiple-cursors-and-iedit)
  - [visual-replace, anzu and visual-regexp](#visual-replace-anzu-and-visual-regexp)
  - [indent-bars and highlight-indent-guides](#indent-bars-and-highlight-indent-guides)
  - [visual-fill-column and olivetti](#visual-fill-column-and-olivetti)
  - [vertico-posframe and mini-frame](#vertico-posframe-and-mini-frame)
  - [winpulse](#winpulse)
- [One configuration for both](#one-configuration-for-both)
- [The options of each feature](#the-options-of-each-feature)
  - [The GPU effects](#the-gpu-effects)
  - [Multiple cursors](#multiple-cursors)
  - [Searching and replacing](#searching-and-replacing)
  - [Completion in a popup](#completion-in-a-popup)
  - [Indent guides](#indent-guides)
  - [Narrow text](#narrow-text)
  - [Notifications on macOS](#notifications-on-macos)

## What is different at the first start

| What you notice | To turn it off, set |
| --- | --- |
| The cursor slides to a place nearby | `gpu-cursor-animation` to `'block` |
| The cursor fades when it blinks | `gpu-cursor-blink-fade` to `nil` |
| The selected window has a border | `gpu-window-border-width` to `nil` |
| A window flashes when you select it | `gpu-window-flash` to `nil` |
| A window fades from one buffer to the next | `gpu-buffer-transitions` to `nil` |
| Popups fade in | `gpu-child-frame-fade-in` to `nil` |
| Popups have round corners | `gpu-child-frame-corner-radius` to `nil` |
| Buttons, labels and tabs have round corners | `gpu-box-corner-radius` to `nil` |
| Box-drawing characters join without gaps | `gpu-builtin-box-drawing` to `nil` |
| `C-M-s`, `C-M-%`, `M-x occur` and similar commands read `(a\|b)` instead of `\(a\\|b\)` | `search-pcre` to `nil` |
| `M-%` reads both texts in one prompt and shows the result in the buffer | `query-replace-live` and `query-replace-show-preview` to `nil` |
| `C-<mouse-1>` adds a cursor, and the buffer menu is on `C-S-<mouse-1>` | the key `C-<down-mouse-1>` to `mouse-buffer-menu` |

All of it together, for your init file:

```elisp
(with-eval-after-load 'gpu
  (setopt gpu-cursor-animation 'block
          gpu-cursor-blink-fade nil
          gpu-window-border-width nil
          gpu-window-flash nil
          gpu-buffer-transitions nil
          gpu-child-frame-fade-in nil
          gpu-child-frame-corner-radius nil
          gpu-box-corner-radius nil
          gpu-builtin-box-drawing nil))
(setopt search-pcre nil
        query-replace-live nil
        query-replace-show-preview nil)
(keymap-global-set "C-<down-mouse-1>" #'mouse-buffer-menu)
(keymap-global-unset "C-<mouse-1>")
```

To start Emacs without the GPU, set the environment variable
`EMACS_GPU_DISABLE` to `1`, or put `(setenv "EMACS_GPU_DISABLE" "1")` in your
init file.

The keys `C->`, `C-<`, `M-S-<down>`, `M-S-<up>` and `M-s m`, which have no
global binding in GNU Emacs, add cursors.  If your configuration or a mode binds
them, that wins.  `M-x report-emacs-bug` opens an issue of emacs-dmacs on GitHub.

Video files open in a buffer that plays them.  To turn that off:

```elisp
(with-eval-after-load 'gpu
  (setopt gpu-video-file-extensions nil)
  (gpu-video-register-auto-mode))
```

## Why these features are built in

A package can only use what Emacs offers to Lisp code.  For most things that
is plenty.  The features here are about what Emacs itself does for every
command or every time it draws a window, and a package has to imitate that
from the outside: it moves overlays after each command, puts properties on
your text, or shows the minibuffer in a second window.  That works, but it can get in
the way of other packages, and some of it takes time.

Built in, a cursor is a cursor, a guide is a part of what redisplay draws, and
the popup is the minibuffer.  The sections below say what that means for each
package.

## Coming from a package

### multiple-cursors and iedit

`C->` and `C-<` do what the README of `multiple-cursors` binds them to, and
`M-s m` adds cursors at all matches.

```elisp
;; Before
(keymap-global-set "C->" #'mc/mark-next-like-this)
(keymap-global-set "C-<" #'mc/mark-previous-like-this)
(keymap-global-set "C-c C-<" #'mc/mark-all-like-this)
(keymap-global-set "C-S-c C-S-c" #'mc/edit-lines)

;; After
(keymap-global-set "C-c C-<" #'multi-cursor-mark-all)
(keymap-global-set "C-S-c C-S-c" #'multi-cursor-edit-lines)
```

| `multiple-cursors` | Built in |
| --- | --- |
| `mc/mark-all-dwim` | `M-s m`, for the function at point; again for the buffer |
| `mc/mark-all-like-this` | `multi-cursor-mark-all` |
| `mc/mark-all-in-region-regexp` | `C-M-%`, the regexp, `M-s m` |
| `mc/skip-to-next-like-this`, `mc/unmark-next-like-this` | `C-.`, `C-,` |
| `mc/cycle-forward`, `mc/cycle-backward` | `C-v`, `M-v` |
| `mc/add-cursor-on-click` | `C-<mouse-1>` |
| `mc/insert-numbers`, `mc/insert-letters` | `multi-cursor-insert-numbers`, `multi-cursor-insert-letters` |
| `mc/vertical-align-with-space` | `multi-cursor-align` |
| `mc/sort-regions`, `mc/reverse-regions` | `multi-cursor-sort-regions`, `multi-cursor-reverse-regions` |
| `mc-hide-unmatched-lines-mode` | `multi-cursor-hide-unmatched-lines-mode` |

| `iedit` | Built in |
| --- | --- |
| `C-;` | `M-s m`, for the function at point; again for the buffer |
| `TAB`, `S-TAB` | `C-v`, `M-v` |
| `M-;`, to leave a match out | go there with `C-v`, then `C-,` |
| `M-n`, `M-p` | `C->`, `C-<` |

`M-s m` selects the matches: type `C-w` to replace them, or turn on
`delete-selection-mode`.

`RET` inserts a newline at every cursor.  `C-g` deactivates the regions, and then
removes the cursors.  If you want `RET` to do the same as `C-g`:

```elisp
(with-eval-after-load 'multi-cursor
  (keymap-set multi-cursor-mode-map "<return>" #'multi-cursor-quit))
```

Emacs decides from what a command does whether it runs at every cursor, and
never asks.  To take over your answers from `multiple-cursors`:

```elisp
(load (locate-user-emacs-file ".mc-lists.el") t)
(setq multi-cursor-commands-for-all (bound-and-true-p mc/cmds-to-run-for-all)
      multi-cursor-commands-once (bound-and-true-p mc/cmds-to-run-once))
```

**Why built in:** `multiple-cursors` draws the other cursors as overlays and
repeats each command for them in `post-command-hook`.  `iedit` copies what you
type in one match to the others.  Here the command loop runs the command at
every cursor, and redisplay draws them.  So a command that asks for something
asks once, redo brings the cursors back like undo does, text that you kill in
another buffer meanwhile can be yanked at all of them, two cursors that meet
become one, and `auto-save-visited-mode` can stay on.

[Manual](https://dakra.github.io/emacs-dmacs/emacs/Multiple-Cursors.html)

### visual-replace, anzu and visual-regexp

`M-%`, `C-M-%`, `replace-string` and `replace-regexp` show a preview
themselves, so you can use the standard keys, and remove those that you gave
to the packages.  The design follows `visual-replace` by Stephane Zermatten.

| Package | Built in |
| --- | --- |
| `visual-replace` | `M-%`, or `replace-string` to replace without a question |
| `visual-replace-selected`, `visual-replace-thing-at-point` | `M-s M-.`, then `M-%` |
| `visual-replace-from-isearch` | `M-%` in Isearch |
| `visual-replace-default-to-full-scope` | `query-replace-whole-buffer` |
| `<down>`, `<up>` in its prompt | `C-s`, `C-r` |
| `anzu-query-replace`, `anzu-query-replace-regexp` | `M-%`, `C-M-%` |
| `anzu-query-replace-at-cursor` | `M-s .`, then `M-%`; `M-s c` makes it case-sensitive |
| `global-anzu-mode` | `(setopt isearch-lazy-count t)`, also in GNU Emacs |
| `vr/replace`, `vr/query-replace` | `replace-regexp`, `C-M-%` |
| `vr/mc-mark` | `C-M-%`, the regexp, `M-s m` |
| `vr/isearch-forward` | `C-M-s` |

Most keys after `M-s` or `M-%` in the prompt are those of `visual-replace`, for
example `r` for a regexp, `w` for whole words and `SPC` for the whole buffer.
Lax whitespace is on `l`, and `p` changes between Perl and Emacs syntax.  To
select a match with the arrow keys, as there:

```elisp
(with-eval-after-load 'query-replace-live
  (keymap-set query-replace-live-map "<down>" #'query-replace-live-next-match)
  (keymap-set query-replace-live-map "<up>"
              #'query-replace-live-previous-match))
```

`visual-regexp-steroids` starts a Python process for regexps with a richer
syntax.  With PCRE, groups with names, lookbehind and `\d` work without it, and
`\n` in the replacement is a newline.  A replacement that is computed is a Lisp
expression, `\,(...)`.

**Why built in:** a preview is useful to everybody who replaces text, so it
belongs to the standard commands.  The regexps are the same in a search, a
replacement and `occur`, and `M-s m` in the prompt puts a cursor at each match.
While you answer for each match, the prompt says which one it is, such as `2/5`,
and all keys of `query-replace` work, also `^` and `u` to go back and undo.

[Manual](https://dakra.github.io/emacs-dmacs/emacs/Replacement-Prompt.html)

### indent-bars and highlight-indent-guides

`indent-guides-mode` draws the guides.  It finds the number of columns per
level from the major mode, and colors that fit the theme.

```elisp
;; Before
(add-hook 'prog-mode-hook #'indent-bars-mode)

;; After
(add-hook 'prog-mode-hook #'indent-guides-mode)
```

| `indent-bars` | Built in |
| --- | --- |
| `indent-bars-spacing-override` | `indent-guides`, for each buffer |
| `indent-bars-color` | the background of the face `indent-guide` |
| `indent-bars-color-by-depth` | `indent-guides-depth-faces` |
| `indent-bars-highlight-current-depth` | `indent-guides-highlight` and the face `indent-guide-current` |
| `indent-bars-pattern` | `indent-guides-dashed` |
| `indent-bars-no-descend-lists`, `indent-bars-treesit-wrap` | `indent-guides-flat-brackets`, a list such as `'(?\( ?\[ ?\{)` |
| `indent-bars-treesit-support`, `indent-bars-treesit-scope` | on by default; `indent-guides-scope-nodes` |
| `indent-bars-ts-color` | the face `indent-guide-outside` |

| `highlight-indent-guides` | Built in |
| --- | --- |
| `highlight-indent-guides-method` `character` | `indent-guides-dashed` to `nil` |
| `highlight-indent-guides-method` `bitmap` | the default |
| `highlight-indent-guides-responsive` | `indent-guides-highlight` |

`highlight-indent-guides` draws a line in the first column too; the built-in ones
begin at the first level of indentation.

`indent-bars` colors each level differently by default.  For the same here:

```elisp
(require 'outline)
(setopt indent-guides-depth-faces
        '(outline-1 outline-2 outline-3 outline-4
          outline-5 outline-6 outline-7 outline-8))
```

**Why built in:** the packages put faces, stipples or `display` strings on the
spaces of your text through Font Lock.  Redisplay draws the built-in guides and
leaves the text alone.  So the guides do not come along when you copy code to
another buffer, they show with tabs whatever `indent-tabs-mode` is, and moving
to a column on a blank line stays on that line.

They cost no time when Emacs highlights code: a Python file of 3,949 lines takes
37 ms with and without them, 71 ms with `indent-bars` and 172 ms with
`highlight-indent-guides`, on a Mac with an M4 Max.  Moving by a line takes
0.17 ms instead of 0.14 ms, about as long as with the packages.

[Manual](https://dakra.github.io/emacs-dmacs/emacs/Indent-Guides.html)

### visual-fill-column and olivetti

`text-area-width-mode` limits the text to `fill-column` columns.  It does not
turn on `visual-line-mode`, which you need to wrap long lines between words.

```elisp
;; Before
(setq-default visual-fill-column-center-text t)
(add-hook 'visual-line-mode-hook #'visual-fill-column-for-vline)

;; After
(setq-default text-area-center t)
(add-hook 'visual-line-mode-hook
          (lambda () (text-area-width-mode (if visual-line-mode 1 -1))))
```

```elisp
;; Before
(setq-default olivetti-body-width 80)
(add-hook 'text-mode-hook #'olivetti-mode)

;; After
(setq-default text-area-width 80
              text-area-center t)
(add-hook 'text-mode-hook
          (lambda ()
            (visual-line-mode)
            (text-area-width-mode)))
```

A line marks the right edge of the text.  For none, use `(setq-default
text-area-border nil)`, and for one on each side, `both`.  To have the fringes
at the edges of the window, use `(setq-default fringes-outside-margins t)`.

**Why built in:** the packages make the window margins wider and adjust them
in hooks.  The built-in width is a part of the layout of the window and needs no
hooks.  So it stays right when you change the font of the buffer or
`fill-column`, or turn on line numbers.  Margins that another package uses stay
as they are, and `display-buffer` splits a wide window into two side by side
without further settings.

[Manual](https://dakra.github.io/emacs-dmacs/emacs/Visual-Line-Mode.html)

### vertico-posframe and mini-frame

`minibuffer-popup-mode` shows the minibuffer in a popup while a command reads
with completion.  Keep Vertico, Icomplete or Fido: they draw the candidates.

```elisp
;; Before
(vertico-posframe-mode)

;; After, at about the same place and size
(setopt minibuffer-popup-position '(frame . center)
        minibuffer-popup-width 0.62
        minibuffer-popup-min-height 11)     ; `vertico-count' plus one
(minibuffer-popup-mode)
```

```elisp
;; Before
(setopt mini-frame-show-parameters '((top . 10) (width . 0.7) (left . 0.5)))
(mini-frame-mode)

;; After
(setopt minibuffer-popup-position '(frame . top)
        minibuffer-popup-width 0.7)
(minibuffer-popup-mode)
```

| Package | Built in |
| --- | --- |
| `vertico-posframe-poshandler` | `minibuffer-popup-position` |
| `vertico-posframe-width` | `minibuffer-popup-width`, as a fraction |
| `vertico-posframe-min-height`, `mini-frame-resize-min-height` | `minibuffer-popup-min-height` |
| `vertico-posframe-parameters`, `mini-frame-show-parameters` | `minibuffer-popup-parameters` |
| `vertico-posframe-border`, `mini-frame-internal-border-color` | the face `minibuffer-popup-border` |
| `vertico-multiform-commands`, `mini-frame-ignore-commands` | `minibuffer-popup-commands` |

For example, to show `M-x` at the top of the frame, and read file names for
`C-x C-f` in the ordinary minibuffer:

```elisp
(setopt minibuffer-popup-commands
        '((execute-extended-command (frame . top) 0.8)
          (find-file)))
```

**Why built in:** `vertico-posframe` shows the buffer of the minibuffer in a
second window, in the popup, while you type in the real one, whose text it
hides.  `mini-frame` puts advice on the functions that read from the minibuffer.
Here the minibuffer itself is in the popup.  So the region and messages show
there, and the window that you came from stays marked as selected.

A key typed in `M-x` with Vertico takes 0.4 ms in this popup, 0.5 ms with
`mini-frame` or without a popup, and 1.2 ms with `vertico-posframe`.

[Manual](https://dakra.github.io/emacs-dmacs/emacs/Completion-Popup.html)

### winpulse

The window that you select flashes by default.  `gpu-window-flash` is the time
in seconds, and `gpu-window-flash-opacity` the strength:

```elisp
;; Before
(winpulse-mode)

;; After: nothing, or for the same duration
(with-eval-after-load 'gpu
  (setopt gpu-window-flash 0.62))
```

**Why built in:** the package changes the background of the default face with a
timer, step by step.  Here the GPU draws a layer over the window, so all of the
window flashes, with the fringes and the current line, and it stays smooth
while Emacs is busy.

[Manual](https://dakra.github.io/emacs-dmacs/gpu/Windows-and-Popups.html)

## One configuration for both

To use the same init file with GNU Emacs, set a package up only where the
built-in feature is missing:

```elisp
(if (fboundp 'indent-guides-mode)
    (use-package indent-guides
      :hook prog-mode)
  (use-package indent-bars
    :ensure t
    :hook prog-mode))

(unless (fboundp 'multi-cursor-mark-next)
  (use-package multiple-cursors
    :ensure t
    :bind (("C->" . mc/mark-next-like-this)
           ("C-<" . mc/mark-previous-like-this))))
```

The other functions to look for are `text-area-width-mode` and
`minibuffer-popup-mode`.  `(with-eval-after-load 'gpu ...)` has no effect in GNU
Emacs, so the options of the GPU backend need no test.  The condition has to be
around `use-package`: with its keywords `:if`, `:when` and `:unless`, `:ensure`
installs the package all the same.

A form for a feature that no package replaces needs a condition too, because
GNU Emacs warns when it does not find the library.  There, the keyword works:

```elisp
(use-package gpu
  :if (locate-library "gpu")
  :custom
  (gpu-cursor-animation 'smear))
```

## The options of each feature

The values after `:custom` are the defaults, and the comments say what else you
can use.  So a form changes nothing until you edit it, and you can leave out
the lines that you do not need.  `:hook` and `:bind` are examples.

### The GPU effects

The effects are on from the start.

```elisp
(use-package gpu
  :custom
  ;; The cursor
  (gpu-cursor-animation 'smooth)        ; the styles are below
  (gpu-cursor-blink-fade 0.2)           ; seconds, nil: blink without a fade
  (gpu-cursor-effects-while-typing t)   ; nil: only for other movements
  (gpu-cursor-smear-duration 0.12)      ; seconds, for the style `smear'
  (gpu-trail-length 20)                 ; for the style `torpedo', 1 to 40
  (gpu-cursor-shader nil)               ; a file, for the style `shader'
  (gpu-cursor-shader-duration 0.5)      ; seconds that the shader runs
  (gpu-cursor-shader-margin 150)        ; pixels around it, nil: whole frame

  ;; Windows and popups
  (gpu-window-border-width 2)           ; nil: no border
  (gpu-window-border-color 'window-divider) ; a face or a color, "#30586c"
  (gpu-inactive-window-border-color nil) ; likewise, for the other windows
  (gpu-window-corner-radius nil)        ; 10: round corners, in pixels
  (gpu-window-gap nil)                  ; 6: pixels between the windows
  (gpu-inactive-window-dim nil)         ; 0.15: dim the other windows
  (gpu-inactive-window-dim-color nil)   ; "black": dim them with this color
  (gpu-window-flash 0.4)                ; seconds, nil: no flash
  (gpu-window-flash-opacity 0.1)        ; up to 1.0
  (gpu-buffer-transitions t)            ; nil: show another buffer at once
  (gpu-buffer-transition-duration 0.15) ; seconds
  (gpu-child-frame-fade-in 0.1)         ; seconds, nil: show popups at once
  (gpu-child-frame-corner-radius 8)     ; pixels, nil: square popups

  ;; Behind the text, and the text
  (gpu-background-image nil)            ; "~/pictures/earth.jpg"
  (gpu-background-image-opacity 0.3)    ; 1.0: the image as it is
  (gpu-builtin-box-drawing t)           ; nil: the characters of the font
  (gpu-box-corner-radius 5)             ; pixels, nil: square labels, buttons

  ;; Videos
  (gpu-video-controls-inside nil)       ; t: over the video, not below it
  (gpu-video-seek-step 5)               ; seconds, for <left> and <right>
  (gpu-video-seek-long-step 60))        ; seconds, for <down> and <up>
```

The styles for `gpu-cursor-animation` are `smooth`, `spring`, `smear`,
`torpedo`, `sonicboom`, `ripple`, `pixiedust` and `shader`, which move, and
`block`, `hollow` and `beam`, which do not.  The manual [shows them in
motion](https://dakra.github.io/emacs-dmacs/gpu/Cursor-Styles.html), and `M-x
gpu-set-cursor` tries one.  `M-x gpu-set-cursor-shader` tries a shader for
Ghostty, for which Emacs needs the programs `glslang` and `spirv-cross`.

For a translucent background with opaque text, which is blurred on macOS:

```elisp
(add-to-list 'default-frame-alist '(alpha-background . 0.8))
(add-to-list 'default-frame-alist '(ns-background-blur . 20))
```

A frame with a background image is opaque, so choose one of the two.  To play
videos on GNU/Linux, Emacs needs libmpv.

`M-x customize-group RET gpu` has a few more options.
[Manual](https://dakra.github.io/emacs-dmacs/gpu/)

### Multiple cursors

`C->`, `C-<`, `M-s m` and `C-<mouse-1>` add cursors without any setup.

```elisp
(use-package multi-cursor
  :bind (("C-c l" . multi-cursor-edit-lines)    ; on each line of the region
         :map multi-cursor-mode-map             ; while there are several
         ("C-c n" . multi-cursor-insert-numbers)
         ("C-c a" . multi-cursor-align)
         ("C-c s" . multi-cursor-sort-regions)
         ("C-c h" . multi-cursor-hide-unmatched-lines-mode))
  :custom
  (multi-cursor-commands-for-all nil)   ; '(eval-last-sexp): run at all cursors
  (multi-cursor-commands-once nil)      ; commands to run at the main one only
  (multi-cursor-edit-lines-short-lines nil) ; ignore: no cursor there,
                                            ; pad: add spaces
  (multi-cursor-hide-unmatched-lines-context 2)) ; lines around each cursor
```

The other cursors have the face `secondary-cursor`.

[Manual](https://dakra.github.io/emacs-dmacs/emacs/Multiple-Cursors.html)

### Searching and replacing

```elisp
(use-package emacs
  :custom
  (search-pcre t)                       ; nil: type regexps in Emacs syntax
  (query-replace-live t)                ; nil: one prompt for each text
  (query-replace-whole-buffer nil)      ; t: do not start at point
  (query-replace-show-preview 'both))   ; replacement-only, or nil: no preview
```

Which syntax a regexp has depends on where it is:

| Where | Syntax |
| --- | --- |
| What you type for a command that searches buffers or marks files, such as `C-M-s`, `C-M-%`, `M-x occur` and `% m` in Dired | Perl; `M-s p` changes it |
| What you type for `M-x project-find-regexp` | Emacs |
| User options and Lisp strings, `"\\(foo\\\|bar\\)"` | Emacs |
| `#"(foo\|bar)"` in Lisp code | Perl |

In the replacement text, `\1` and `\&` stand for a group and the match, as
always in Emacs.

Another Emacs cannot read a file with `#"..."` in it, so do not use it in an
init file that you share with GNU Emacs, or in a package.  To put a string into
such a regexp, quote it with `pcre-quote`:

```elisp
(string-match (concat #"^\s*" (pcre-quote name) #"\b") line)
```

Manual: [a table of the
differences](https://dakra.github.io/emacs-dmacs/emacs/Regexp-Search.html), and
[regexps in Lisp code](https://dakra.github.io/emacs-dmacs/elisp/PCRE-Regexps.html)

### Completion in a popup

```elisp
(use-package minibuffer-popup
  :hook (after-init . minibuffer-popup-mode)
  :custom
  (minibuffer-popup-position '(window . bottom)) ; window or frame, and
                                                 ; top, center or bottom
  (minibuffer-popup-width 0.95)         ; as a part of the window or frame
  (minibuffer-popup-min-height 1)       ; lines
  (minibuffer-popup-commands nil)       ; settings for single commands
  (minibuffer-popup-parameters          ; frame parameters, for example
   '((left-fringe . 4)                  ; (alpha-background . 0.8)
     (right-fringe . 4))))
```

A value for `minibuffer-popup-commands` is
[above](#vertico-posframe-and-mini-frame).  The border has the background color
of the face `minibuffer-popup-border`.

[Manual](https://dakra.github.io/emacs-dmacs/emacs/Completion-Popup.html)

### Indent guides

```elisp
(use-package indent-guides
  :hook (prog-mode yaml-ts-mode)
  :custom
  (indent-guides-highlight 'depth)      ; the guide at the level of point stands
                                        ; out; block: only around point, or nil
  (indent-guides-dashed t)              ; nil: solid lines
  (indent-guides-scope-only nil)        ; t: hide the dim guides, see below
  (indent-guides-scope-lines 3)         ; the smallest block that counts
  (indent-guides-flat-brackets nil)     ; '(?\( ?\[ ?\{): one level inside these
  (indent-guides-depth-faces nil)       ; faces, for a color for each level
  (indent-guides-character nil))        ; for text terminals, nil: ?│ or ?|
```

In tree-sitter modes, the guides outside of the function, statement or YAML block
around point are dim.  `indent-guides-scope-nodes` says what counts as such a
block in each language.  The colors are the backgrounds of the faces
`indent-guide`, `indent-guide-current` and `indent-guide-outside`.  A value for
`indent-guides-depth-faces` is [above](#indent-bars-and-highlight-indent-guides).

[Manual](https://dakra.github.io/emacs-dmacs/emacs/Indent-Guides.html)

### Narrow text

```elisp
(use-package text-area-width
  :hook (((org-mode markdown-ts-mode) . text-area-width-mode)
         (text-area-width-mode . visual-line-mode)) ; wrap between words
  :custom
  (text-area-width t)                   ; `fill-column', or a number of columns
  (text-area-center nil)                ; t: in the middle of the window
  (text-area-border 'right))            ; both: a line on each side, nil: none
```

For another width in some buffers, set `text-area-width` there:

```elisp
(add-hook 'org-mode-hook (lambda () (setq text-area-width 100)))
```

[Manual](https://dakra.github.io/emacs-dmacs/emacs/Visual-Line-Mode.html)

### Notifications on macOS

`ns-notifications-notify` works like `notifications-notify` on GNU/Linux:

```elisp
(ns-notifications-notify
 :title "Build finished"
 :on-action (ns-notifications-show-buffer))   ; a click shows this buffer
```

macOS asks once whether Emacs may show notifications.  Emacs has to run from
its app and have a graphical frame, which a daemon gets with the first
`emacsclient -c`.  The module `notifications` of ERC uses them, too.

[Manual](https://dakra.github.io/emacs-dmacs/elisp/Desktop-Notifications.html)
