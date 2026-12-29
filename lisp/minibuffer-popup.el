;;; minibuffer-popup.el --- complete in a child frame  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Free Software Foundation, Inc.

;; Keywords: convenience, frames

;; This file is part of GNU Emacs.

;; GNU Emacs is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; GNU Emacs is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with GNU Emacs.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; `minibuffer-popup-mode' shows the minibuffer in a child frame over the
;; text while a command reads with completion.  The child frame has a
;; minibuffer window of its own, so everything that displays candidates
;; in the minibuffer, such as Icomplete, works there as well.

;;; Code:

(defgroup minibuffer-popup nil
  "Completion in a child frame."
  :group 'minibuffer
  :version "32.1")

(defcustom minibuffer-popup-position '(window . bottom)
  "Where to show the popup.
The value is a cons cell (AREA . PLACE).  AREA is `window' for the
selected window or `frame' for the selected frame.  PLACE is `top',
`center' or `bottom'."
  :type '(cons (choice (const window) (const frame))
               (choice (const top) (const center) (const bottom))))

(defcustom minibuffer-popup-width 0.95
  "Width of the popup, as a fraction of the width of its area."
  :type 'float)

(defcustom minibuffer-popup-min-height 1
  "The least number of lines of the popup.
It grows up to the height of its area if the text needs more lines."
  :type 'natnum)

(defcustom minibuffer-popup-commands nil
  "Settings for single commands.
Each element has the form (COMMAND POSITION WIDTH) with the values to use
instead of `minibuffer-popup-position' and `minibuffer-popup-width'.
With an element (COMMAND), COMMAND reads in the ordinary minibuffer."
  :type '(alist :key-type (symbol :tag "Command")
                :value-type
                (choice (const :tag "No popup" nil)
                        (list (sexp :tag "Position") (float :tag "Width")))))

(defcustom minibuffer-popup-parameters '((left-fringe . 4) (right-fringe . 4))
  "Additional frame parameters of the popup."
  :type '(alist :key-type symbol :value-type sexp)
  :set (lambda (symbol value)
         (set-default symbol value)
         (when (fboundp 'minibuffer-popup--delete-frames)
           (minibuffer-popup--delete-frames))))

(defface minibuffer-popup-border '((t :background "gray50"))
  "Face whose background is the color of the popup's border.")

(defun minibuffer-popup--delete-frames ()
  "Delete the popups that are not in use."
  (dolist (frame (frame-list))
    (when-let* ((popup (frame-parameter frame 'minibuffer-popup-frame))
                ((frame-live-p popup))
                ((not (frame-visible-p popup))))
      ;; Another frame can use the minibuffer of the popup.
      (ignore-errors (delete-frame popup)))))

(defun minibuffer-popup--frame ()
  "Return the popup of the selected frame, make it if necessary."
  (let ((popup (frame-parameter nil 'minibuffer-popup-frame))
        (font (frame-parameter nil 'font)))
    ;; A cloned frame has the parameter of the original.
    (unless (and (frame-live-p popup)
                 (eq (frame-parent popup) (selected-frame)))
      (setq popup
            (let ((after-make-frame-functions nil))
              (make-frame
               `(,@minibuffer-popup-parameters
                 (parent-frame . ,(selected-frame))
                 (minibuffer . only)
                 (visibility . nil)
                 (no-accept-focus . t)
                 (no-other-frame . t)
                 (desktop-dont-save . t)
                 (client . nil)
                 (undecorated . t)
                 (unsplittable . t)
                 (fullscreen . nil)
                 (font . ,font)
                 (child-frame-border-width . 1)
                 (internal-border-width . 1)
                 (menu-bar-lines . 0)
                 (tool-bar-lines . 0)
                 (tab-bar-lines . 0)
                 (vertical-scroll-bars . nil)
                 (horizontal-scroll-bars . nil)
                 (right-divider-width . 0)
                 (bottom-divider-width . 0)))))
      (set-frame-parameter nil 'minibuffer-popup-frame popup))
    (unless (equal font (frame-parameter popup 'font))
      (set-frame-parameter popup 'font font))
    (let ((color (face-background 'minibuffer-popup-border nil t)))
      (unless (equal color (face-background 'child-frame-border popup))
        (set-face-background 'child-frame-border color popup)))
    popup))

(defun minibuffer-popup--window ()
  "Return the minibuffer window of the popup for the selected frame.
Return nil if the current command does not use the popup."
  (let ((settings (assq this-command minibuffer-popup-commands)))
    (unless (or (and settings (null (cdr settings)))
                (not (display-graphic-p))
                ;; This is the popup or another child frame, or its
                ;; minibuffer is already somewhere else.
                (frame-parent)
                (not (eq (window-frame (minibuffer-window)) (selected-frame))))
      (pcase-let ((`(,area . ,place) (or (nth 1 settings)
                                         minibuffer-popup-position))
                  (popup (minibuffer-popup--frame)))
        (set-frame-parameter
         popup 'minibuffer-popup
         (list (unless (eq area 'frame)
                 (or (and (window-minibuffer-p) (minibuffer-selected-window))
                     (selected-window)))
               place
               (or (nth 2 settings) minibuffer-popup-width)))
        ;; What displays candidates needs the width.
        (minibuffer-popup--fit-width popup)
        (frame-root-window popup)))))

(defun minibuffer-popup--edges (frame)
  "Return the pixel edges of the area of the popup FRAME."
  (let* ((window (car (frame-parameter frame 'minibuffer-popup)))
         (parent (frame-parent frame))
         (area (if (and (window-live-p window)
                        (eq (window-frame window) parent))
                   window
                 (frame-root-window parent))))
    (pcase-let ((`(,left ,top ,right ,bottom) (window-pixel-edges area)))
      ;; Do not cover the mode line.
      (list left top right
            (- bottom (window-mode-line-height
                       (if (window-live-p area)
                           area
                         (frame-selected-window parent))))))))

(defun minibuffer-popup--fit-width (frame)
  "Fit the width of the popup FRAME to its area and return its left edge."
  (pcase-let* ((`(,left ,_ ,right ,_) (minibuffer-popup--edges frame))
               (fraction (nth 2 (frame-parameter frame 'minibuffer-popup)))
               (char-width (frame-char-width frame))
               (border (- (frame-native-width frame) (frame-text-width frame)))
               (columns (floor (- (* (- right left) fraction) border)
                               char-width))
               (width (* char-width (max 1 columns))))
    (unless (= width (frame-text-width frame))
      (set-frame-width frame width nil t))
    (+ left (max 0 (/ (- right left width border) 2)))))

(defun minibuffer-popup--fit (frame)
  "Fit the popup FRAME to its area and its text, and show it.
While FRAME is visible, its height only grows, unless
`resize-mini-windows' is t."
  (pcase-let*
      ((left (minibuffer-popup--fit-width frame))
       (`(,_ ,top ,_ ,bottom) (minibuffer-popup--edges frame))
       (visible (frame-visible-p frame))
       (line (frame-char-height frame))
       (border (- (frame-native-height frame) (frame-text-height frame)))
       (max-height (max line (- bottom top border)))
       (height (min max-height
                    (max (* line minibuffer-popup-min-height)
                         (cdr (window-text-pixel-size (frame-root-window frame)
                                                      nil nil nil max-height))
                         (if (and visible (not (eq resize-mini-windows t)))
                             (frame-text-height frame)
                           0))))
       (y (pcase (nth 1 (frame-parameter frame 'minibuffer-popup))
            ('top top)
            ('center (/ (+ top bottom (- height) (- border)) 2))
            (_ (- bottom height border)))))
    (unless (and (= height (frame-text-height frame))
                 (equal (frame-position frame) (cons left y)))
      (modify-frame-parameters
       frame `((left . ,left) (top . ,y) (height . (text-pixels . ,height)))))
    (unless visible
      (make-frame-visible frame))))

(defun minibuffer-popup--resize (frame)
  "Fit FRAME if it is the popup in which its parent frame reads."
  (when-let* ((parent (frame-parent frame))
              ((frame-parameter frame 'minibuffer-popup))
              ((eq (minibuffer-window parent) (frame-root-window frame))))
    (minibuffer-popup--fit frame)))

(defun minibuffer-popup--follow (frame)
  "Fit the popup of FRAME after windows of FRAME changed their size."
  (let ((popup (frame-parameter frame 'minibuffer-popup-frame)))
    (when (and (frame-live-p popup) (frame-visible-p popup))
      (minibuffer-popup--resize popup))))

(defun minibuffer-popup--run-in-parent (command)
  "Call COMMAND interactively in the parent of the selected popup."
  (let ((popup (selected-frame))
        (parent (frame-parent)))
    (with-selected-frame (or parent popup)
      (call-interactively command))
    ;; Restoring a window configuration, as for a tab, resets the focus.
    (when (and parent (eq (selected-frame) popup))
      (redirect-frame-focus parent popup))))

(defvar minibuffer-popup--map (make-sparse-keymap)
  "Keymap for the popup, where commands for a frame are for its parent.")

(dolist (command '( clone-frame delete-frame delete-other-frames
                    iconify-frame other-frame save-buffers-kill-terminal
                    suspend-frame tab-close tab-close-other tab-duplicate
                    tab-move tab-new tab-next tab-previous tab-undo
                    toggle-frame-fullscreen toggle-frame-maximized))
  (let ((name (intern (format "minibuffer-popup--%s" command))))
    (defalias name
      (lambda () (interactive) (minibuffer-popup--run-in-parent command))
      (format "Run `%s' in the parent of the popup." command))
    (function-put name 'completion-predicate #'ignore)
    (put name 'repeat-map (get command 'repeat-map))
    (define-key minibuffer-popup--map (vector 'remap command) name)))

(defun minibuffer-popup--max-lines ()
  "Return `max-mini-window-height' as a number of lines.
A float there means a fraction of the parent frame."
  (if (floatp max-mini-window-height)
      (max 1 (floor (* max-mini-window-height
                       (frame-height (frame-parent)))))
    max-mini-window-height))

(defun minibuffer-popup--completing-read (function &rest args)
  "Call FUNCTION with ARGS so that it reads in the popup."
  (let ((read-minibuffer-window-function
         (lambda ()
           ;; Only this read uses the popup, not what is read meanwhile.
           (setq read-minibuffer-window-function nil)
           (minibuffer-popup--window))))
    (apply function args)))

(defun minibuffer-popup--setup ()
  "Fit the popup to the text of the current minibuffer if it is there."
  (when (frame-parameter nil 'minibuffer-popup)
    (setq-local resize-mini-frames #'minibuffer-popup--resize
                max-mini-window-height (minibuffer-popup--max-lines)
                ;; Completion packages replace the local map.
                minor-mode-overriding-map-alist
                `((minibuffer-popup-mode . ,minibuffer-popup--map)
                  ,@minor-mode-overriding-map-alist))))

(defvar windmove-allow-all-windows)

(defun minibuffer-popup--window-in-direction (direction window next)
  "Return the window in DIRECTION from WINDOW, where NEXT is without the popup.
The popup is between the window that it covers and the next one above, if
its place is `top', or below otherwise.  If its area is the frame, it is
beyond the last window in this direction."
  (let* ((mini (minibuffer-window (window-frame window)))
         (popup (window-frame mini))
         (settings (frame-parameter popup 'minibuffer-popup))
         (area (nth 0 settings))
         (top (eq (nth 1 settings) 'top)))
    (cond
     ((not (and settings (minibuffer-window-active-p mini))) next)
     ((eq window mini)
      (let ((origin (if (window-live-p area)
                        area
                      (get-mru-window (frame-parent popup) t))))
        (cond
         ((eq direction (if top 'down 'up)) origin)
         ((or (eq origin area) (memq direction '(left right)))
          (window-in-direction direction origin windmove-allow-all-windows
                               nil nil 'nomini)))))
     ((and (eq direction (if top 'up 'down))
           (if (window-live-p area)
               (eq window area)
             (null next)))
      mini)
     (t next))))

;;;###autoload
(define-minor-mode minibuffer-popup-mode
  "Show the minibuffer in a child frame while reading with completion.
The options `minibuffer-popup-position', `minibuffer-popup-width' and
`minibuffer-popup-commands' say where."
  :global t
  (if minibuffer-popup-mode
      (progn
        (add-hook 'minibuffer-setup-hook #'minibuffer-popup--setup -90)
        (add-hook 'window-size-change-functions #'minibuffer-popup--follow)
        (add-function :around (default-value 'completing-read-function)
                      #'minibuffer-popup--completing-read))
    (remove-hook 'minibuffer-setup-hook #'minibuffer-popup--setup)
    (remove-hook 'window-size-change-functions #'minibuffer-popup--follow)
    (remove-function (default-value 'completing-read-function)
                     #'minibuffer-popup--completing-read)
    (minibuffer-popup--delete-frames)))

(provide 'minibuffer-popup)

;;; minibuffer-popup.el ends here
