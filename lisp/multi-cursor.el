;;; multi-cursor.el --- Edit at several places at once  -*- lexical-binding: t; -*-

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

;; A buffer can have several cursors.  Point is the main one.  Commands
;; that edit or move run at all of them, and undo takes back what a
;; command did at all cursors in one step.
;;
;; Commands that add cursors:
;;
;;   `multi-cursor-mark-next', `multi-cursor-mark-previous'
;;       at the next match of the region, or on the next line
;;   `multi-cursor-skip', `multi-cursor-unmark'
;;       move or remove the outermost cursor in the direction in which
;;       the last one was added; there are also `multi-cursor-skip-next',
;;       `multi-cursor-unmark-previous' and so on.  After a jump to another
;;       cursor, `multi-cursor-unmark' removes that one.
;;   `multi-cursor-mark-more'
;;       the above with the arrow keys
;;   `multi-cursor-mark-next-symbol', `multi-cursor-mark-previous-symbol'
;;       at the next place where the symbol at point is a whole symbol
;;   `multi-cursor-mark-all', `multi-cursor-mark-all-dwim'
;;   `multi-cursor-edit-lines'
;;       on each line of the region
;;   `multi-cursor-toggle-at-mouse'
;;       at a mouse click
;;
;; `multi-cursor-next-cursor' and `multi-cursor-previous-cursor' make
;; another cursor the main one, which the window shows.
;;
;; Commands for existing cursors: `multi-cursor-align',
;; `multi-cursor-insert-numbers', `multi-cursor-insert-letters',
;; `multi-cursor-reverse-regions', `multi-cursor-sort-regions' and
;; `multi-cursor-hide-unmatched-lines-mode'.  C-g deactivates the regions,
;; and then removes all cursors but the main one.
;;
;; Default keys:
;;
;;   C->, M-S-<down>   `multi-cursor-mark-next'
;;   C-<, M-S-<up>     `multi-cursor-mark-previous'
;;   M-s m             `multi-cursor-mark-all-dwim'
;;   C-<mouse-1>       `multi-cursor-toggle-at-mouse'
;;
;; While there are several cursors:
;;
;;   C-.               `multi-cursor-skip'
;;   C-,               `multi-cursor-unmark'
;;   C-v, M-v          `multi-cursor-next-cursor',
;;                     `multi-cursor-previous-cursor'
;;
;; Which commands run at all cursors:
;;
;; 1. The options `multi-cursor-commands-for-all' and
;;    `multi-cursor-commands-once' decide first.
;; 2. Then the symbol property `multi-cursor' of the command.  It can be
;;    `all', `once', or `edit': run the command once, and make its text
;;    change at the other cursors as well.
;; 3. A command whose `interactive' form has the code letter `e' runs
;;    once.  A command that has `*' or `^' there, or the property
;;    `delete-selection', runs at all cursors.
;; 4. Any other command runs at the main cursor.  It is repeated at the
;;    others if it changed text, point, the mark or the kill ring there,
;;    or did so earlier in the session.
;;
;; For packages:
;;
;; - Set the property `multi-cursor' of a command as described above.
;; - `pre-command-hook' and `post-command-hook' run once per command.  A
;;   function on these hooks whose symbol has the property `multi-cursor'
;;   with the value `all' runs at every cursor.
;; - Add variables that hold state of one cursor to
;;   `multi-cursor-variables'.
;; - `multi-cursor-positions' returns the other cursors,
;;   `multi-cursor-call' calls a function at every cursor, and
;;   `multi-cursor-mirror-edit' repeats a text change at the others.

;;; Code:

(require 'cl-lib)
(eval-when-compile (require 'subr-x))

(defgroup multi-cursor nil
  "Edit at several places at once."
  :group 'editing
  :version "32.1")

(defcustom multi-cursor-commands-for-all nil
  "Commands that always run at all cursors.
This is for commands that change neither text, point, the mark nor the
kill ring, such as `eval-last-sexp', and for motion commands that do not
use the code letter `^' in their `interactive' form."
  :type '(repeat (symbol :tag "Command")))

(defcustom multi-cursor-commands-once nil
  "Commands that run only at the main cursor."
  :type '(repeat (symbol :tag "Command")))

(defcustom multi-cursor-edit-lines-short-lines nil
  "What `multi-cursor-edit-lines' does with lines that are too short.
If nil, put the cursor at the end of the line."
  :type '(choice (const :tag "Cursor at the end of the line" nil)
                 (const :tag "No cursor" ignore)
                 (const :tag "Extend the line" pad)))

(defcustom multi-cursor-hide-unmatched-lines-context 2
  "Lines shown around cursors by `multi-cursor-hide-unmatched-lines-mode'."
  :type 'natnum)

(defvar multi-cursor-variables
  '( kill-ring kill-ring-yank-pointer yank-undo-function mark-ring
     transient-mark-mode temporary-goal-column cycle-spacing--context
     dabbrev--abbrev-char-regexp dabbrev--check-other-buffers
     dabbrev--friend-buffer-list dabbrev--last-abbrev-location
     dabbrev--last-abbreviation dabbrev--last-buffer
     dabbrev--last-buffer-found dabbrev--last-direction
     dabbrev--last-expansion dabbrev--last-expansion-location
     dabbrev--last-table
     he-num he-string-beg he-string-end he-search-string he-expand-list
     he-tried-table he-search-loc he-search-loc2 he-search-bw
     he-search-bufs he-searched-n-bufs he-search-window)
  "Variables of which each cursor has its own value.")

;;; Which commands run at all cursors

(dolist (command
         '( self-insert-command insert-char default-indent-new-line
            delete-char delete-forward-char delete-backward-char
            delete-region delete-indentation delete-pair
            kill-line kill-visual-line kill-whole-line kill-word
            backward-kill-word kill-sentence backward-kill-sentence kill-sexp
            backward-kill-sexp kill-paragraph backward-kill-paragraph
            kill-region kill-ring-save copy-region-as-kill append-next-kill
            zap-to-char zap-up-to-char yank-pop xterm-paste
            set-mark-command exchange-point-and-mark mark-word mark-sexp
            mark-paragraph mark-defun
            upcase-word downcase-word capitalize-word upcase-region
            downcase-region capitalize-region upcase-char
            indent-for-tab-command indent-region indent-rigidly
            indent-rigidly-left indent-rigidly-right indent-relative
            tab-to-tab-stop c-indent-command c-indent-line-or-region
            cperl-indent-command tcl-indent-command
            comment-line dabbrev-expand hippie-expand
            expand-abbrev org-kill-line org-cycle
            ;; On `pre-command-hook'.
            delete-selection-pre-hook))
  (put command 'multi-cursor 'all))

(dolist (command
         '( undo undo-only undo-redo
            beginning-of-buffer end-of-buffer mark-whole-buffer goto-line
            goto-line-relative goto-char move-to-window-line
            move-to-window-line-top-bottom
            scroll-up-command scroll-down-command scroll-up scroll-down
            scroll-up-line scroll-down-line scroll-other-window
            scroll-other-window-down scroll-left scroll-right recenter
            recenter-top-bottom recenter-other-window reposition-window
            universal-argument universal-argument-more digit-argument
            negative-argument
            execute-extended-command execute-extended-command-for-buffer
            eval-expression keyboard-quit keyboard-escape-quit
            kmacro-start-macro kmacro-start-macro-or-insert-counter
            kmacro-end-macro kmacro-end-or-call-macro
            kmacro-end-and-call-macro kmacro-call-macro call-last-kbd-macro
            start-kbd-macro end-kbd-macro
            query-replace query-replace-regexp replace-string replace-regexp
            fill-paragraph
            save-buffer save-some-buffers write-file revert-buffer
            revert-buffer-quick read-only-mode
            wdired-finish-edit wdired-exit wdired-abort-changes
            other-window delete-window delete-other-windows
            split-window-below split-window-right balance-windows
            switch-to-buffer switch-to-buffer-other-window next-buffer
            previous-buffer kill-buffer kill-current-buffer find-file
            other-frame suspend-frame
            isearch-forward isearch-backward isearch-forward-regexp
            isearch-backward-regexp isearch-forward-symbol-at-point
            next-error previous-error xref-find-definitions xref-go-back
            xref-go-forward pop-global-mark imenu
            narrow-to-region narrow-to-defun widen
            text-scale-adjust text-scale-increase text-scale-decrease
            describe-key describe-function describe-variable describe-mode
            describe-bindings describe-symbol describe-command
            overwrite-mode rectangle-mark-mode))
  (put command 'multi-cursor 'once))

(dolist (command '(completion-at-point complete-symbol ispell-word))
  (put command 'multi-cursor 'edit))

(defvar multi-cursor--repeated (make-hash-table :test #'eq)
  "Commands that had an effect at the main cursor in this session.")

(defvar repeat-previous-repeated-command)

(defun multi-cursor--command-class (command)
  "Return how COMMAND runs: `all', `once', `edit', or nil if unknown."
  (cond
   ;; The state of a search belongs to the main cursor.
   ((bound-and-true-p isearch-mode) 'once)
   ((memq command multi-cursor-commands-for-all) 'all)
   ((memq command multi-cursor-commands-once) 'once)
   ((eq command 'repeat)
    (multi-cursor--command-class
     (if (eq last-repeatable-command 'repeat)
         repeat-previous-repeated-command
       last-repeatable-command)))
   ((and (eq command 'kmacro-start-macro-or-insert-counter)
         (or defining-kbd-macro executing-kbd-macro))
    'all)
   ((and (symbolp command) (function-get command 'multi-cursor)))
   (t
    (let ((spec (cadr (interactive-form command))))
      (cond
       ((and (stringp spec) (string-match-p "\\(?:\\`[@*^]*\\|\n\\)e" spec))
        'once)
       ((or (and (stringp spec) (string-match-p "\\`@*[*^]" spec))
            (and (symbolp command) (function-get command 'delete-selection)))
        'all))))))

;;; Cursors

(defvar killed-rectangle)
(defvar multi-cursor-mode)
(defvar multi-cursor-hide-unmatched-lines-mode)

(cl-defstruct (multi-cursor--cursor
               (:constructor multi-cursor--make-cursor)
               (:conc-name multi-cursor--)
               (:copier nil))
  "The state of a cursor while no command runs at it.
VARIABLES is the value of `multi-cursor-variables' when the state was
stored.  VALUES has an element for each of them: nil, or a cons of whether
the variable has a buffer-local value, and that value.  COMMAND is the
value of `this-command' after the last command at the cursor."
  id
  (point (make-marker))
  (mark (make-marker))
  active
  variables
  values
  command
  overlay
  region)

(defvar-local multi-cursor--kill-ring nil
  "The value of `kill-ring' after the last command at all cursors.")

(defvar-local multi-cursor--main-command nil
  "The value of `this-command' after the last command at the main cursor.
It is nil if that command did not run at the others.")

(defvar-local multi-cursor--main-active nil
  "Whether the main region was active when the cursors were last updated.")

(defvar-local multi-cursor--whole-symbols nil
  "Non-nil if only whole symbols are matches of the regions.")

(defvar-local multi-cursor--direction 1
  "The direction in which the last cursor was added, 1 or -1.")

(defvar-local multi-cursor--jump nil
  "The direction of the last jump to another cursor, 1 or -1.
It is nil if a cursor was added since then.")

(defvar-local multi-cursor--place nil
  "The window and the position of the main cursor, as (WINDOW . MARKER).
In a clone of the buffer, the marker is still in the original.")

(defvar multi-cursor--last-id 0
  "The number of the newest cursor.")

(defvar-local multi-cursor--before nil
  "The state before the current command: (UNDO-LIST . CURSORS).
See `multi-cursor--snapshot'.")

(defvar-local multi-cursor--first-id nil
  "The number of the first cursor since `multi-cursor-quit'.
Undo brings back only this cursor and those after it.")

(defvar multi-cursor--running nil
  "The recursion depth at which a command runs for all cursors, or nil.")

(defun multi-cursor--save (cursor)
  "Store point, the mark and `multi-cursor-variables' in CURSOR."
  (set-marker (multi-cursor--point cursor) (point))
  (set-marker (multi-cursor--mark cursor) (mark t))
  (setf (multi-cursor--active cursor) mark-active
        (multi-cursor--variables cursor) multi-cursor-variables
        (multi-cursor--values cursor)
        (mapcar (lambda (variable)
                  (and (boundp variable)
                       (cons (local-variable-p variable)
                             (symbol-value variable))))
                multi-cursor-variables)))

(defun multi-cursor--restore (cursor)
  "Set point, the mark and `multi-cursor-variables' from CURSOR."
  (goto-char (multi-cursor--point cursor))
  (set-marker (mark-marker) (multi-cursor--mark cursor))
  (setq mark-active (multi-cursor--active cursor))
  (cl-loop
   for variable in (multi-cursor--variables cursor)
   for saved in (multi-cursor--values cursor)
   do (cond
       ((car saved) (set (make-local-variable variable) (cdr saved)))
       (saved
        (when (local-variable-p variable) (kill-local-variable variable))
        (unless (eq (symbol-value variable) (cdr saved))
          (set variable (cdr saved))))
       (t (multi-cursor--copy-marker variable))))
  (unless (eq (multi-cursor--variables cursor) multi-cursor-variables)
    (dolist (variable multi-cursor-variables)
      (unless (memq variable (multi-cursor--variables cursor))
        (multi-cursor--copy-marker variable)))))

(defun multi-cursor--copy-marker (variable)
  "Copy the marker in VARIABLE, whose library was loaded after the last save."
  (when (and (boundp variable) (markerp (symbol-value variable)))
    (set variable (copy-marker (symbol-value variable)))))

(defun multi-cursor--kills (cursor)
  "Return the kill ring of CURSOR."
  (cdr (nth (or (cl-position 'kill-ring (multi-cursor--variables cursor)) 0)
            (multi-cursor--values cursor))))

(defun multi-cursor--copy-kills (cursor)
  "Give CURSOR the current kill ring.
It gets a first cons of its own, which `kill-append' modifies."
  (let ((ring (and kill-ring (cons (car kill-ring) (cdr kill-ring)))))
    (cl-loop
     for variable in (multi-cursor--variables cursor)
     for cell on (multi-cursor--values cursor)
     do (pcase variable
          ('kill-ring (setcar cell (cons nil ring)))
          ('kill-ring-yank-pointer
           (setcar cell (cons nil (if (eq kill-ring-yank-pointer kill-ring)
                                      ring
                                    kill-ring-yank-pointer))))))))

(defun multi-cursor--share-kills ()
  "Give all cursors a kill that was made at the main cursor only.
That is a kill in another buffer, or by a command that ran once."
  (unless (eq kill-ring multi-cursor--kill-ring)
    (mapc #'multi-cursor--copy-kills multi-cursor--cursors)
    (setq multi-cursor--kill-ring kill-ring)))

(defun multi-cursor--start (cursor)
  "Return the start of the active region of CURSOR, or its position."
  (if (multi-cursor--active cursor)
      (min (multi-cursor--point cursor) (multi-cursor--mark cursor))
    (marker-position (multi-cursor--point cursor))))

(defun multi-cursor--end (cursor)
  "Return the end of the active region of CURSOR, or its position."
  (if (multi-cursor--active cursor)
      (max (multi-cursor--point cursor) (multi-cursor--mark cursor))
    (marker-position (multi-cursor--point cursor))))

(defun multi-cursor--accessible-p (cursor)
  "Return non-nil if CURSOR exists and is in the accessible portion."
  (and (marker-buffer (multi-cursor--point cursor))
       (<= (point-min) (multi-cursor--start cursor)
           (multi-cursor--end cursor) (point-max))))

(defun multi-cursor--before-p (a b)
  "Return non-nil if cursor A is before cursor B."
  (let ((start-a (multi-cursor--start a))
        (start-b (multi-cursor--start b)))
    (or (< start-a start-b)
        (and (= start-a start-b)
             (< (multi-cursor--end a) (multi-cursor--end b))))))

(defun multi-cursor--draw (cursor)
  "Show CURSOR and its region where they are."
  (let ((point (marker-position (multi-cursor--point cursor)))
        (overlay (multi-cursor--overlay cursor)))
    (if (not overlay)
        (progn
          (setq overlay (setf (multi-cursor--overlay cursor)
                              (make-overlay point point)))
          (overlay-put overlay 'multi-cursor t)
          (overlay-put overlay 'secondary-cursor t))
      (unless (and (eq (overlay-start overlay) point)
                   (eq (overlay-end overlay) point))
        (move-overlay overlay point point))))
  (let ((start (multi-cursor--start cursor))
        (end (multi-cursor--end cursor))
        (region (multi-cursor--region cursor)))
    (cond
     ((= start end)
      (when region (delete-overlay region)))
     (region (move-overlay region start end (current-buffer)))
     (t
      (setq region (setf (multi-cursor--region cursor)
                         (make-overlay start end)))
      (overlay-put region 'multi-cursor t)
      (overlay-put region 'face 'region)
      ;; As in `redisplay-highlight-region-function'.
      (overlay-put region 'priority '(nil . 100))))))

(defun multi-cursor--delete (cursor)
  "Remove CURSOR from the display and from `multi-cursor--cursors'."
  (when (multi-cursor--overlay cursor)
    (delete-overlay (multi-cursor--overlay cursor)))
  (when (multi-cursor--region cursor)
    (delete-overlay (multi-cursor--region cursor)))
  (set-marker (multi-cursor--point cursor) nil)
  (set-marker (multi-cursor--mark cursor) nil)
  (setq multi-cursor--cursors (delq cursor multi-cursor--cursors)))

(defun multi-cursor--delete-all ()
  "Remove all cursors but the main one."
  (let ((cursors multi-cursor--cursors))
    (setq multi-cursor--cursors nil)
    ;; The markers of the newest cursors are found first.
    (mapc #'multi-cursor--delete
          (sort cursors :key #'multi-cursor--id :reverse t))))

(defvar org-fold-show-context-detail)

(defun multi-cursor--show (start end)
  "Open the folded text from START to END, as a search that ends there does.
A place between folded and visible text counts as visible."
  (when (and (<= (point-min) start end (point-max)) (invisible-p start))
    (when (= start end)
      (setq start (max (point-min) (1- start))))
    (when (and (< start end) (invisible-p start))
      (save-excursion
        (goto-char end)
        (let ((search-invisible 'open)
              (isearch-opened-overlays nil)
              ;; By default Org also shows all siblings of the heading,
              ;; which takes long for many places.
              (org-fold-show-context-detail '((default . ancestors))))
          (funcall isearch-filter-predicate start end)
          (isearch-clean-overlays))))))

(defun multi-cursor-add (point &optional mark)
  "Add a cursor at POINT, with an active region from MARK if that is non-nil.
If that is in folded text, open it.  Call `multi-cursor-update' after
adding cursors."
  (multi-cursor--show (min point (or mark point)) (max point (or mark point)))
  (setq multi-cursor--jump nil)
  (let ((cursor (multi-cursor--make-cursor
                 :id (cl-incf multi-cursor--last-id))))
    (multi-cursor--save cursor)
    (set-marker (multi-cursor--point cursor) point)
    (set-marker (multi-cursor--mark cursor) mark)
    (setf (multi-cursor--active cursor) (and mark t))
    (cl-loop
     for cell on (multi-cursor--values cursor)
     for variable in multi-cursor-variables
     for value = (cdar cell)
     do (cond
         ((eq variable 'mark-ring) (setcar cell (list t)))
         ((markerp value)
          (setcar cell (cons (caar cell) (copy-marker value))))))
    (multi-cursor--copy-kills cursor)
    (push cursor multi-cursor--cursors)))

(defun multi-cursor--sort ()
  "Put `multi-cursor--cursors' in buffer order."
  (setq multi-cursor--cursors
        (sort multi-cursor--cursors #'multi-cursor--before-p)))

(defun multi-cursor--exchange (cursor &optional position)
  "Make CURSOR the main one, and return a new cursor where that was.
It was at POSITION, or at point if that is nil."
  (let ((main (multi-cursor--make-cursor)))
    (multi-cursor--share-kills)
    (multi-cursor--save main)
    (when position
      (set-marker (multi-cursor--point main) position))
    (multi-cursor--restore cursor)
    (setq multi-cursor--kill-ring kill-ring)
    ;; For undo, it takes the place of CURSOR.
    (setf (multi-cursor--id main) (multi-cursor--id cursor))
    (multi-cursor--delete cursor)
    (push main multi-cursor--cursors)
    main))

(defun multi-cursor--follow-window ()
  "Keep all cursors if another window of the buffer has been selected.
If point in that window is at a cursor, that one becomes the main one.
Then set `multi-cursor--place'."
  (when (eq (window-buffer) (current-buffer))
    (let* ((marker (cdr multi-cursor--place))
           (valid (and marker (eq (marker-buffer marker) (current-buffer))))
           (cursor (and valid
                        (not (eq (car multi-cursor--place) (selected-window)))
                        (/= (point) marker)
                        (cl-find (point) multi-cursor--cursors
                                 :key #'multi-cursor--point :test #'=))))
      (when cursor
        (multi-cursor--exchange cursor marker)
        (setq multi-cursor--main-active mark-active))
      (setq multi-cursor--place
            (cons (selected-window)
                  (if valid (set-marker marker (point)) (point-marker)))))))

(defun multi-cursor-update ()
  "Merge cursors that have met, and show the others.
Turn `multi-cursor-mode' on or off, depending on whether there are any
cursors other than point."
  (multi-cursor--follow-window)
  (multi-cursor--merge)
  (mapc #'multi-cursor--draw multi-cursor--cursors)
  ;; The command loop deactivates the mark after the command.
  (setq multi-cursor--main-active (and mark-active (not deactivate-mark)))
  (unless (eq (and multi-cursor--cursors t) multi-cursor-mode)
    (let ((first-id (or multi-cursor--first-id
                        (and multi-cursor--cursors
                             (apply #'min (mapcar #'multi-cursor--id
                                                  multi-cursor--cursors))))))
      (multi-cursor-mode (if multi-cursor--cursors 1 -1))
      (setq multi-cursor--first-id first-id))))

(defun multi-cursor--merge (&optional edited)
  "Remove cursors that are at the same position as another one.
Of two active regions on the same side of that position, the larger one
stays.  If the regions are on different sides, both cursors stay.  If
EDITED is non-nil, an empty main region is one that has just been deleted,
and another region that starts or ends there stays."
  (multi-cursor--sort)
  (let ((seen (make-hash-table :test #'eql))
        (point (point))
        (mark (and mark-active
                   (if (eql (mark t) (point)) (and edited 'deleted)
                     (mark t)))))
    (cl-flet ((add (position mark object)
                (push (cons mark object) (gethash position seen))))
      (add point mark nil)
      (dolist (cursor multi-cursor--cursors)
        (let* ((position (marker-position (multi-cursor--point cursor)))
               (mark (and (multi-cursor--active cursor)
                          (marker-position (multi-cursor--mark cursor))))
               (mark (and (not (eql mark position)) mark))
               (same (cl-find-if
                      (lambda (other)
                        (or (null mark) (null (car other))
                            (and (not (eq (car other) 'deleted))
                                 (eq (< mark position)
                                     (< (car other) position)))))
                      (gethash position seen))))
          (cond
           ((null same) (add position mark cursor))
           ;; Extend the region of the cursor that stays.
           (t
            (when (and mark
                       (or (null (car same))
                           (> (abs (- mark position))
                              (abs (- (car same) position)))))
              (setcar same mark)
              (if (cdr same)
                  (progn (set-marker (multi-cursor--mark (cdr same)) mark)
                         (setf (multi-cursor--active (cdr same)) t))
                (set-marker (mark-marker) mark)
                (setq mark-active t)))
            (multi-cursor--delete cursor))))))))

(defun multi-cursor-positions ()
  "Return the positions of the cursors other than point, in buffer order."
  (mapcar (lambda (cursor) (marker-position (multi-cursor--point cursor)))
          multi-cursor--cursors))

;;; Undo

(defun multi-cursor--snapshot ()
  "Return the undo list and the positions of all cursors.
The positions are a list whose first element is (POINT . MARK) for the
main cursor, and the others are (ID POINT . MARK)."
  (cons buffer-undo-list
        (cons (cons (point) (mark t))
              (mapcar (lambda (cursor)
                        (cons (multi-cursor--id cursor)
                              (cons (marker-position
                                     (multi-cursor--point cursor))
                                    (marker-position
                                     (multi-cursor--mark cursor)))))
                      multi-cursor--cursors))))

;; The undo list of a buffer can outlive the session, as with the package
;; `undo-fu-session'.
;;;###autoload
(defun multi-cursor--undo (positions)
  "Put the cursors at POSITIONS, as part of undoing a command.
POSITIONS has the form that `multi-cursor--snapshot' describes.  Only move
point if the cursors are from before the last `multi-cursor-quit'."
  (push (list 'apply #'multi-cursor--undo positions) buffer-undo-list)
  (goto-char (caar positions))
  (when (if (cdr positions)
            (and multi-cursor--first-id
                 (cl-every (lambda (position)
                             (>= (car position) multi-cursor--first-id))
                           (cdr positions)))
          multi-cursor--cursors)
    (deactivate-mark)
    (set-marker (mark-marker) (cdar positions))
    (setq mark-active nil)
    (let ((old (make-hash-table :test #'eql)))
      (dolist (cursor multi-cursor--cursors)
        (puthash (multi-cursor--id cursor) cursor old))
      (dolist (position (cdr positions))
        (let ((cursor (gethash (car position) old)))
          (if cursor
              (remhash (car position) old)
            (multi-cursor-add (cadr position))
            (setq cursor (car multi-cursor--cursors)
                  multi-cursor--last-id (max multi-cursor--last-id
                                             (car position)))
            (setf (multi-cursor--id cursor) (car position)))
          (set-marker (multi-cursor--point cursor) (cadr position))
          (set-marker (multi-cursor--mark cursor) (cddr position))
          (setf (multi-cursor--active cursor) nil)))
      (maphash (lambda (_ cursor) (multi-cursor--delete cursor)) old))
    (multi-cursor-update)))

(defun multi-cursor--record-undo (before)
  "Make the changes since BEFORE one step for undo.
BEFORE is what `multi-cursor--snapshot' returned before the changes.
Undoing or redoing that step also restores the cursors."
  (let* ((old (car before))
         (undo-p (lambda (entry) (eq (car-safe (cdr-safe entry))
                                     #'multi-cursor--undo)))
         (cell buffer-undo-list)
         last boundary)
    ;; The first change is after any boundary at the start of the list.
    (while (and (consp cell) (not (eq cell old)) (null (car cell)))
      (setq boundary t
            cell (cdr cell)))
    (unless (or (eq cell old) (not (consp cell))
                ;; The command was an undo.
                (gethash cell undo-equiv-table))
      (setq buffer-undo-list cell)
      ;; An amalgamating command may have removed a boundary that was the
      ;; first element of OLD.
      (while (and (consp cell) (not (eq cell old))
                  (not (and (consp old) (null (car old))
                            (eq cell (cdr old)))))
        (if (car cell)
            (setq last cell)
          (setq boundary t)
          (setcdr last (cdr cell)))
        (setq cell (cdr cell)))
      (let ((entry (list 'apply #'multi-cursor--undo (cdr before))))
        (cond
         ;; There are no changes, or their start is not in the list anymore.
         ((or (null last) (and (null cell) old)))
         ((or (null cell) (and (eq cell old) (null (car cell))))
          (setcdr last (cons entry cell)))
         (boundary
          (setcdr last (cons entry (cons nil cell))))
         ;; The changes were amalgamated with those of the last command.
         ;; Keep the cell in the list, a change group may start there.
         ((funcall undo-p (car cell))
          (setcar cell (caadr before)))
         (t (setcdr last (cons entry cell)))))
      ;; Have the next command add a boundary.
      (undo-auto--undoable-change)
      (push (list 'apply #'multi-cursor--undo (cdr (multi-cursor--snapshot)))
            buffer-undo-list))))

(defmacro multi-cursor--as-one-command (&rest body)
  "Evaluate BODY, which changes text at several cursors.
Then update the cursors, and make the changes one step for undo."
  (declare (indent 0) (debug t))
  (cl-with-gensyms (before buffer)
    `(let ((,before (or multi-cursor--before (multi-cursor--snapshot)))
           (,buffer (current-buffer)))
       (setq multi-cursor--before nil)
       (unwind-protect
           (progn ,@body)
         (when (buffer-live-p ,buffer)
           (with-current-buffer ,buffer
             (multi-cursor-update)
             (multi-cursor--record-undo ,before)))))))

;;; Running commands

(defun multi-cursor--advance (cursors advance)
  "Make the markers of CURSORS stay after text that is inserted at them.
If ADVANCE is nil, make them stay before it."
  (dolist (cursor cursors)
    (set-marker-insertion-type (multi-cursor--point cursor) advance)
    (set-marker-insertion-type (multi-cursor--mark cursor) advance)))

(defun multi-cursor--inside (cursors near-p start end)
  "Return those of CURSORS that are after START and before END.
Leave out those whose active region continues outside.  CURSORS are in the
order of their distance from the main one.  Stop at the first one that is
not NEAR-P, a function of the start and the end of its region."
  (let (inside)
    (while (and cursors
                (marker-buffer (multi-cursor--point (car cursors)))
                (let ((from (multi-cursor--start (car cursors)))
                      (to (multi-cursor--end (car cursors))))
                  (when (and (< start (multi-cursor--point (car cursors)) end)
                             (<= start from to end))
                    (push (car cursors) inside))
                  (funcall near-p from to)))
      (pop cursors))
    inside))

(defun multi-cursor--other-windows ()
  "Return the other windows of the buffer whose point is at a cursor.
The value is a list of (WINDOW CURSOR BEFORE AFTER).  CURSOR is nil for the
main cursor.  BEFORE and AFTER are markers at point of the window, which
stay before and after text that is inserted there."
  (cl-loop for window in (delq (selected-window)
                               (get-buffer-window-list nil nil t))
           for point = (window-point window)
           for cursor = (cl-find point multi-cursor--cursors
                                 :key #'multi-cursor--point :test #'=)
           when (or cursor (= point (point)))
           collect (list window cursor
                         (copy-marker point) (copy-marker point t))))

(defun multi-cursor--update-windows (windows)
  "Put point of WINDOWS where their cursors are after a command.
WINDOWS is a value of `multi-cursor--other-windows'.  A window that was at
the main cursor stays there only if text was inserted, so that it can show
another place.  Leave a window alone if the command moved its point."
  (pcase-dolist (`(,window ,cursor ,before ,after) windows)
    (when (and (eq (window-buffer window) (marker-buffer before))
               (not (eq window (selected-window)))
               (= (window-point window) before))
      (set-window-point window
                        (if (and cursor
                                 (marker-buffer (multi-cursor--point cursor)))
                            (multi-cursor--point cursor)
                          after)))
    (set-marker before nil)
    (set-marker after nil)))

(defun multi-cursor--call-at-others (main-function function &optional skip)
  "Call MAIN-FUNCTION at the main cursor, then FUNCTION at each other one.
FUNCTION is called with the cursor as its argument.  Do not call it if
MAIN-FUNCTION returns nil.  If SKIP is non-nil, do not call it at a cursor
that was inside text which has been deleted at another one."
  ;; Two regions can share a boundary.  For the text that is inserted at
  ;; one cursor to stay out of the region of its neighbor, the cursors
  ;; after it have to advance and those before it must not.
  (let* ((buffer (current-buffer))
         (main (multi-cursor--make-cursor))
         (cursors (multi-cursor--sort))
         ;; The cursors at which FUNCTION has not been called yet.
         before after
         windows inside skipped
         (before-change
          (lambda (start end)
            (setq inside
                  (and (> (- end start) 1)
                       (nconc (multi-cursor--inside
                               before (lambda (_from to) (> to start))
                               start end)
                              (multi-cursor--inside
                               after (lambda (from _to) (< from end))
                               start end))))))
         (after-change
          (lambda (start end _length)
            (when (= start end)
              (setq skipped (nconc inside skipped)))
            (setq inside nil))))
    (multi-cursor--share-kills)
    (multi-cursor--save main)
    (setq windows (multi-cursor--other-windows))
    (dolist (cursor cursors)
      (when (multi-cursor--accessible-p cursor)
        (if (multi-cursor--before-p cursor main)
            (push cursor before)
          (push cursor after))))
    (setq after (nreverse after))
    (multi-cursor--advance before nil)
    (multi-cursor--advance after t)
    (when skip
      (add-hook 'before-change-functions before-change nil t)
      (add-hook 'after-change-functions after-change nil t))
    (unwind-protect
        (when (funcall main-function)
          (multi-cursor--save main)
          (let ((window (selected-window))
                (window-start (copy-marker (window-start)))
                (vscroll (window-vscroll nil t))
                (hscroll (window-hscroll))
                (all-before before))
            (multi-cursor--advance (list main) t)
            (unwind-protect
                (cl-flet ((run (cursor advance)
                            ;; A command can narrow the buffer, or remove
                            ;; cursors.
                            (when (and (multi-cursor--accessible-p cursor)
                                       (not (memq cursor skipped)))
                              (multi-cursor--restore cursor)
                              (unwind-protect
                                  (funcall function cursor)
                                (when (marker-buffer
                                       (multi-cursor--point cursor))
                                  (set-buffer buffer)
                                  (multi-cursor--save cursor)))
                              (multi-cursor--advance (list cursor) advance))))
                  (while before
                    (run (pop before) t))
                  (multi-cursor--advance (cons main all-before) nil)
                  (while after
                    (run (pop after) nil)))
              (unless (eq (selected-window) window)
                (select-window window))
              (multi-cursor--restore main)
              (unless (= (window-start) window-start)
                (set-window-start nil window-start t))
              (unless (= (window-vscroll nil t) vscroll)
                (set-window-vscroll nil vscroll t))
              (unless (= (window-hscroll) hscroll)
                (set-window-hscroll nil hscroll))
              (set-marker window-start nil))))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (remove-hook 'before-change-functions before-change t)
          (remove-hook 'after-change-functions after-change t)
          (setq multi-cursor--kill-ring kill-ring)))
      (multi-cursor--update-windows windows)
      (multi-cursor--advance cursors nil)
      (set-marker (multi-cursor--point main) nil)
      (set-marker (multi-cursor--mark main) nil))))

(defun multi-cursor--hook-functions (hook)
  "Return the functions on HOOK that run at every cursor."
  (let (functions)
    (dolist (function (append (and (local-variable-p hook)
                                   (ensure-list (symbol-value hook)))
                              (ensure-list (default-value hook))))
      (when (and (symbolp function)
                 (eq (function-get function 'multi-cursor) 'all))
        (push function functions)))
    (nreverse functions)))

(defun multi-cursor--line-move-visual ()
  "Return the value of `line-move-visual' for a cursor other than the main one.
In truncated lines, moving by columns of the screen works only for a
column that the window shows."
  (and line-move-visual
       (or (not (or truncate-lines (truncated-partial-width-window-p)))
           (and (zerop (window-hscroll))
                (< (max (current-column)
                        (cond
                         ((not (memq last-command
                                     '(next-line previous-line)))
                          0)
                         ((consp temporary-goal-column)
                          (car temporary-goal-column))
                         (t temporary-goal-column)))
                   (/ (window-width) 2))))))

(defun multi-cursor--command-at-point (keys command)
  "Return the command for KEYS at point if it runs at all cursors.
Otherwise return COMMAND, the one at the main cursor.  They differ if the
binding depends on the text around point, as that of DEL does in
`electric-pair-mode'."
  (let ((binding (key-binding keys t)))
    (if (and (commandp binding)
             (eq (multi-cursor--command-class binding) 'all))
        binding
      command)))

(defun multi-cursor--run (command repeated record-flag keys class)
  "Run COMMAND at the main cursor, and then maybe REPEATED at the others.
RECORD-FLAG and KEYS are as in `call-interactively'.  CLASS is what
`multi-cursor--command-class' returned for REPEATED.  Return the value of
COMMAND, and signal its error."
  (let* ((buffer (current-buffer))
         (window (selected-window))
         (tick (buffer-chars-modified-tick))
         (start (point))
         (line (pos-bol))
         (mark (mark t))
         (active mark-active)
         (kill (car kill-ring))
         (order (progn
                  ;; A search can have moved point to another cursor.
                  (multi-cursor--merge deactivate-mark)
                  (multi-cursor--in-order)))
         kills
         (prefix current-prefix-arg)
         (event last-command-event)
         (last last-command)
         (consecutive (and last (eq last multi-cursor--main-command)))
         main-command
         (typed (this-single-command-keys))
         (typed (and (not (eq repeated 'self-insert-command))
                     (eq (key-binding typed t) repeated)
                     typed))
         (pre (multi-cursor--hook-functions 'pre-command-hook))
         (post (multi-cursor--hook-functions 'post-command-hook))
         (answers (list nil))
         (paste interprogram-paste-function)
         pasted
         (complete completion-in-region-function)
         value main-error errors main-deactivate changed repeat completion
         ;; The positions of the other cursors before the command, while
         ;; it has moved all cursors to the same place.
         (jumped (null class)) other-line origins)
    (multi-cursor--as-one-command
      (multi-cursor--call-at-others
       (lambda ()
         (condition-case-unless-debug err
             (let ((replayed-input answers)
                   ;; The other cursors paste the same text.
                   (interprogram-paste-function
                    (and paste
                         (lambda ()
                           (let ((text (funcall paste)))
                             (when text (setq pasted text))
                             text))))
                   ;; Complete at the main cursor only, and insert the
                   ;; same text at the others.
                   (completion-in-region-function
                    (lambda (&rest args)
                      (let (value)
                        (setq completion
                              (multi-cursor--watch-edit
                               (lambda () (setq value (apply complete args)))))
                        value))))
               (setq value (call-interactively command record-flag keys)))
           (error (setq main-error err)))
         (setq main-deactivate deactivate-mark
               main-command this-command)
         (and (eq (current-buffer) buffer)
              (eq (selected-window) window)
              (eq (window-buffer) buffer)
              (not (eq (car main-error) 'buffer-read-only))
              (progn
                (setq changed (/= tick (buffer-chars-modified-tick)))
                ;; Undo has restored all cursors.
                (unless (and changed
                             (undo--last-change-was-undo-p buffer-undo-list))
                  (setq repeat
                        (multi-cursor--repeat-p
                         repeated class
                         (or changed
                             (/= start (point))
                             (not (eql mark (mark t)))
                             (not (eq active mark-active))
                             (not (eq kill (car kill-ring))))))))
              (progn
                (unless (eq kill (car kill-ring))
                  (push nil kills))
                (setq start (point)))))
       (lambda (cursor)
         (let ((origin (point))
               (origin-tick (buffer-chars-modified-tick))
               (kill (car kill-ring))
               (current-prefix-arg prefix)
               (prefix-arg nil)
               (last-command-event event)
               (last-command (if consecutive (multi-cursor--command cursor)
                               last))
               (this-command
                (if typed (multi-cursor--command-at-point typed repeated)
                  repeated))
               (replayed-input answers)
               (disable-point-adjustment nil)
               ;; The window is not scrolled horizontally for this cursor.
               (auto-window-vscroll nil)
               (line-move-visual (multi-cursor--line-move-visual))
               (blink-matching-paren nil)
               (completion-in-region-function
                (lambda (&rest _)
                  (when completion
                    (multi-cursor--repeat-edit completion)
                    t)))
               (interprogram-paste-function
                (let ((text pasted))
                  (and text (lambda () (prog1 text (setq text nil))))))
               (interprogram-cut-function nil)
               (message-log-max nil)
               (select-active-regions nil)
               (activate-mark-hook nil)
               (deactivate-mark-hook nil))
           (when (/= line (pos-bol))
             (setq other-line t))
           (setq deactivate-mark nil)
           (condition-case-unless-debug err
               (progn
                 (mapc #'funcall pre)
                 (unless (eq this-command 'ignore)
                   (call-interactively this-command nil keys))
                 (mapc #'funcall post))
             (error (push err errors)))
           (setf (multi-cursor--command cursor) this-command)
           (set-buffer buffer)
           (when deactivate-mark (deactivate-mark))
           (internal--adjust-point
            origin (/= origin-tick (buffer-chars-modified-tick)))
           (unless (eq kill (car kill-ring))
             (push cursor kills))
           (if (and jumped (not changed) (= (point) start))
               (push (cons cursor origin) origins)
             (setq jumped nil))))
       ;; The check takes time, and typing deletes at most the region.
       (or active (not (eq repeated 'self-insert-command))))
      (setq deactivate-mark main-deactivate)
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (setq multi-cursor--main-command (and repeat main-command))
          (multi-cursor--join-kills order kills)
          (unless repeat
            (multi-cursor--deactivate-regions active))))
      ;; A command that is not known may go to a certain place, as opposed
      ;; to moving from where it starts.  Then only the main cursor moves.
      (when (and jumped other-line)
        (remhash repeated multi-cursor--repeated)
        (pcase-dolist (`(,cursor . ,origin) origins)
          (when (marker-buffer (multi-cursor--point cursor))
            (set-marker (multi-cursor--point cursor) origin)))))
    (cond
     (main-error (signal (car main-error) (cdr main-error)))
     (errors
      (message "%s at %d of %d cursors" (error-message-string (car errors))
               (length errors) (length order))))
    value))

(defun multi-cursor--in-order ()
  "Return the cursors in buffer order, with nil for the main one."
  (let* ((main (multi-cursor--make-cursor))
         (after (progn
                  (multi-cursor--save main)
                  (cl-member-if-not
                   (lambda (cursor) (multi-cursor--before-p cursor main))
                   multi-cursor--cursors))))
    (set-marker (multi-cursor--point main) nil)
    (set-marker (multi-cursor--mark main) nil)
    (append (cl-ldiff multi-cursor--cursors after) (list nil) after nil)))

(defun multi-cursor--join-kills (order killed)
  "Join the kills of cursors that have met by killing.
ORDER is a list of the cursors in the order of their kills, with nil for
the main one, and KILLED are those that the last command killed at."
  (when (cdr killed)
    (cl-flet ((place (cursor)
                (if cursor (marker-position (multi-cursor--point cursor))
                  (point))))
      (setq order (seq-filter (lambda (cursor) (memq cursor killed)) order))
      (while order
        (let ((place (place (car order)))
              group)
          (while (and order (eql (place (car order)) place))
            (push (pop order) group))
          (setq group (nreverse group))
          (when (and place (cdr group))
            (let ((kill (mapconcat
                         (lambda (cursor)
                           (car (if cursor (multi-cursor--kills cursor)
                                  kill-ring)))
                         group)))
              (dolist (cursor group)
                (if cursor
                    (setcar (multi-cursor--kills cursor) kill)
                  (kill-new kill t))))))))))

(defun multi-cursor--deactivate-regions (active)
  "Deactivate the other regions if that of the main cursor was deactivated.
ACTIVE is non-nil if it was active before."
  (when (and active (or deactivate-mark (not mark-active)))
    (dolist (cursor multi-cursor--cursors)
      (setf (multi-cursor--active cursor) nil))))

(defun multi-cursor--repeat-p (command class effect)
  "Return non-nil if COMMAND of CLASS should run at the other cursors.
EFFECT is non-nil if it had an effect at the main cursor."
  (cond
   ((eq class 'all))
   ((and (eq command 'repeat-complex-command)
         (memq (multi-cursor--command-class (caar command-history))
               '(once edit)))
    nil)
   (effect (puthash command t multi-cursor--repeated))
   ((gethash command multi-cursor--repeated))
   (t
    (when (and (symbolp command) (not executing-kbd-macro)
               (not (current-message)))
      (message "`%s' ran only at the main cursor" command))
    nil)))

(defun multi-cursor--call-interactively (command record-flag keys)
  "Call COMMAND like `call-interactively' does, but for all cursors.
RECORD-FLAG and KEYS are as in that function."
  (let* ((repeated
          ;; `delete-selection-mode' replaces a command by `ignore' if
          ;; deleting the region at the main cursor was all it had to do.
          (if (and (eq command 'ignore)
                   (function-get real-this-command 'delete-selection))
              real-this-command
            command))
         (class (and (not (eql multi-cursor--running (recursion-depth)))
                     (multi-cursor--own-cursors-p)
                     (or (multi-cursor--command-class repeated) 'unknown))))
    (cond
     ((null class)
      (call-interactively command record-flag keys))
     ((eq class 'once)
      (let ((buffer (current-buffer)))
        (prog1 (call-interactively command record-flag keys)
          (when (buffer-live-p buffer)
            (with-current-buffer buffer
              (setq multi-cursor--before nil)
              ;; A prefix argument does not change `last-command'.
              (unless prefix-arg
                (setq multi-cursor--main-command nil))))
          ;; A search moves point over other cursors.
          (when (and (eq (current-buffer) buffer)
                     (not (bound-and-true-p isearch-mode)))
            (multi-cursor--deactivate-regions multi-cursor--main-active)
            (multi-cursor-update)))))
     ((eq class 'edit)
      (setq multi-cursor--main-command nil)
      (multi-cursor-mirror-edit
       (lambda () (call-interactively command record-flag keys))))
     (t
      (let ((multi-cursor--running (recursion-depth)))
        (multi-cursor--run command repeated record-flag keys
                           (and (eq class 'all) class)))))))

(defun multi-cursor--own-cursors-p ()
  "Return non-nil if `multi-cursor--cursors' are in the current buffer.
Forget them if they were copied from another buffer, as happens for an
indirect buffer."
  (or (null multi-cursor--cursors)
      (eq (marker-buffer (multi-cursor--point (car multi-cursor--cursors)))
          (current-buffer))
      (progn
        (setq multi-cursor--cursors nil)
        (multi-cursor-mode -1)
        (save-restriction
          (widen)
          (remove-overlays nil nil 'multi-cursor t))
        nil)))

(defun multi-cursor-call (function)
  "Call FUNCTION at each cursor, and return nil.
FUNCTION is called with one argument, the number of the cursor in buffer
order, starting at zero.  Point, the mark and `multi-cursor-variables'
are those of the cursor.  The main cursor comes first, and the order of
the others is not specified."
  (let* ((multi-cursor--running (recursion-depth))
         (main (multi-cursor--make-cursor))
         (active mark-active)
         (numbers (make-hash-table :test #'eq))
         (number -1))
    (multi-cursor--save main)
    (dolist (cursor (sort (cons main (seq-filter #'multi-cursor--accessible-p
                                                 multi-cursor--cursors))
                          #'multi-cursor--before-p))
      (puthash cursor (cl-incf number) numbers))
    (multi-cursor--as-one-command
      (multi-cursor--call-at-others
       (lambda () (funcall function (gethash main numbers)) t)
       (lambda (cursor) (funcall function (gethash cursor numbers))))
      (multi-cursor--deactivate-regions (or active deactivate-mark)))
    (set-marker (multi-cursor--point main) nil)
    (set-marker (multi-cursor--mark main) nil)
    nil))

(defun multi-cursor--watch-edit (function)
  "Call FUNCTION and return the change that it makes to the text at point.
The value is nil if there is none, and otherwise (OLD LEFT NEW OFFSET):
NEW replaces OLD, of which LEFT characters were before point, and point is
OFFSET characters after the start of NEW."
  (let* ((buffer (current-buffer))
         (start (point-marker))
         (end (copy-marker (point) t))
         (old "")
         (left 0)
         (watch (lambda (from to)
                  ;; Extend the text between START and END if the change
                  ;; includes or touches it.
                  (when (and (<= from end) (>= to start))
                    (when (< from start)
                      (setq old (concat (buffer-substring-no-properties
                                         from start)
                                        old)
                            left (+ left (- start from)))
                      (set-marker start from))
                    (when (> to end)
                      (setq old (concat old (buffer-substring-no-properties
                                             end to)))
                      (set-marker end to))))))
    (add-hook 'before-change-functions watch nil t)
    (unwind-protect
        (progn
          (funcall function)
          (when (eq (current-buffer) buffer)
            (let ((new (buffer-substring-no-properties start end)))
              (unless (equal old new)
                (list old left new
                      (if (<= start (point) end)
                          (- (point) start)
                        (length new)))))))
      (when (buffer-live-p buffer)
        (with-current-buffer buffer
          (remove-hook 'before-change-functions watch t)))
      (set-marker start nil)
      (set-marker end nil))))

(defun multi-cursor--repeat-edit (edit)
  "Make EDIT at point, if the text there is the same.
EDIT is a value of `multi-cursor--watch-edit'."
  (pcase-let* ((`(,old ,left ,new ,offset) edit)
               (from (- (point) left))
               (to (+ from (length old))))
    (when (and (<= (point-min) from) (<= to (point-max))
               (equal old (buffer-substring-no-properties from to)))
      (goto-char from)
      (delete-region from to)
      (insert new)
      (goto-char (+ from offset)))))

(defun multi-cursor-mirror-edit (function)
  "Call FUNCTION, and make its text change at the other cursors too.
FUNCTION is called without arguments at the main cursor, and its value is
returned.  Only the change that includes or touches point counts: if
FUNCTION replaces the word before point, the same word before each other
cursor is replaced.  A cursor that has other text there is left alone."
  (if (or (null multi-cursor--cursors) (not (multi-cursor--own-cursors-p))
          (eql multi-cursor--running (recursion-depth)))
      (funcall function)
    (let ((multi-cursor--running (recursion-depth))
          (active mark-active)
          value edit)
      (multi-cursor--as-one-command
        (multi-cursor--call-at-others
         (lambda ()
           (setq edit (multi-cursor--watch-edit
                       (lambda () (setq value (funcall function))))))
         (lambda (_cursor) (multi-cursor--repeat-edit edit)))
        (multi-cursor--deactivate-regions active))
      value)))

;;; The mode

(defvar-keymap multi-cursor-mode-map
  :doc "Keymap that is active while there are several cursors."
  "<remap> <keyboard-quit>" #'multi-cursor-quit
  "C-." #'multi-cursor-skip
  "C-," #'multi-cursor-unmark
  "C-v" #'multi-cursor-next-cursor
  "M-v" #'multi-cursor-previous-cursor)

(define-minor-mode multi-cursor-mode
  "Mode that is on while the buffer has several cursors.
Turning it off removes all cursors but the main one, which is point.  If
the cursors have killed different texts, `yank-rectangle' then inserts
these, each on its own line.  Use a command such as
`multi-cursor-mark-next' to add cursors.

\\{multi-cursor-mode-map}"
  :lighter (:eval (format " mc:%d" (1+ (length multi-cursor--cursors))))
  :interactive nil
  (cond
   (multi-cursor-mode
    ;; Take precedence over the keys of other minor modes, such as Flyspell.
    (setf (alist-get 'multi-cursor-mode minor-mode-overriding-map-alist)
          multi-cursor-mode-map)
    (add-hook 'pre-command-hook #'multi-cursor--pre-command -100 t)
    (add-hook 'clone-indirect-buffer-hook #'multi-cursor--own-cursors-p nil t)
    (add-hook 'change-major-mode-hook #'multi-cursor--turn-off nil t))
   (t
    (setq minor-mode-overriding-map-alist
          ;; An indirect buffer can share the list.
          (assq-delete-all 'multi-cursor-mode
                           (copy-sequence minor-mode-overriding-map-alist)))
    (remove-hook 'pre-command-hook #'multi-cursor--pre-command t)
    (remove-hook 'clone-indirect-buffer-hook #'multi-cursor--own-cursors-p t)
    (remove-hook 'change-major-mode-hook #'multi-cursor--turn-off t)
    (when multi-cursor-hide-unmatched-lines-mode
      (multi-cursor-hide-unmatched-lines-mode -1))
    (multi-cursor--share-kills)
    (multi-cursor--set-killed-rectangle)
    (multi-cursor--delete-all)
    (when (and multi-cursor--place
               (eq (marker-buffer (cdr multi-cursor--place)) (current-buffer)))
      (set-marker (cdr multi-cursor--place) nil))
    (setq multi-cursor--before nil
          multi-cursor--first-id nil
          multi-cursor--place nil
          multi-cursor--direction 1
          multi-cursor--jump nil
          multi-cursor--whole-symbols nil))))

(defun multi-cursor--turn-off ()
  "Turn `multi-cursor-mode' off."
  (multi-cursor-mode -1))

(defun multi-cursor--pre-command ()
  "Remember the state before a command."
  (multi-cursor--follow-window)
  (setq multi-cursor--before (multi-cursor--snapshot)))

(defun multi-cursor--set-killed-rectangle ()
  "If the cursors have different kills, make them the killed rectangle."
  (let* ((cursors multi-cursor--cursors)
         (kills (mapcar (lambda (cursor)
                          (or (car (multi-cursor--kills cursor)) ""))
                        cursors))
         (position (cl-position-if
                    (lambda (cursor) (> (multi-cursor--start cursor) (point)))
                    cursors)))
    (when (and kills
               (cl-some (lambda (kill) (not (equal kill (car kill-ring))))
                        kills))
      (let ((tail (nthcdr (or position (length kills)) kills)))
        (setq killed-rectangle
              (mapcar #'substring-no-properties
                      (append (butlast kills (length tail))
                              (list (or (car kill-ring) ""))
                              tail)))))))

(defun multi-cursor-quit ()
  "Deactivate the regions, or remove all cursors but the main one.
With a prefix argument, cancel that and deactivate the regions, like
`keyboard-quit'."
  (interactive)
  (if (not (or current-prefix-arg mark-active
               (cl-some #'multi-cursor--active multi-cursor--cursors)))
      (multi-cursor-mode -1)
    ;; Also if `transient-mark-mode' is off.
    (deactivate-mark t)
    (multi-cursor--deactivate-regions t)
    (when current-prefix-arg
      (multi-cursor-update)
      (keyboard-quit))))

;;; Adding and removing cursors

(defun multi-cursor--outermost (direction)
  "Return the first or last cursor, or nil if that is the main one.
DIRECTION is 1 for the last one, -1 for the first one.  Ignore cursors
outside the accessible portion of the buffer."
  (multi-cursor--sort)
  (let ((order (seq-filter (lambda (cursor)
                             (or (null cursor)
                                 (multi-cursor--accessible-p cursor)))
                           (multi-cursor--in-order))))
    (car (if (> direction 0) (last order) order))))

(defun multi-cursor--fix-direction ()
  "Reverse the direction if all cursors are on the other side of point."
  (when (and (null (multi-cursor--outermost multi-cursor--direction))
             (multi-cursor--outermost (- multi-cursor--direction)))
    (setq multi-cursor--direction (- multi-cursor--direction))))

(defun multi-cursor--region-regexp (symbols)
  "Return a regexp that matches the texts of all regions.
If SYMBOLS is non-nil, it matches only whole symbols."
  (let ((texts (list (buffer-substring-no-properties
                      (region-beginning) (region-end)))))
    (dolist (cursor multi-cursor--cursors)
      (let ((start (multi-cursor--start cursor))
            (end (multi-cursor--end cursor)))
        (when (and (< start end) (multi-cursor--accessible-p cursor))
          (cl-pushnew (buffer-substring-no-properties start end) texts
                      :test #'equal))))
    (if symbols (concat "\\_<" (regexp-opt texts) "\\_>")
      (regexp-opt texts))))

(defun multi-cursor--mark-symbol ()
  "Make the symbol at point the region."
  (let ((bounds (or (bounds-of-thing-at-point 'symbol)
                    (user-error "No symbol at point"))))
    (goto-char (cdr bounds))
    (push-mark (car bounds) t t)))

(defun multi-cursor--line-hidden-p ()
  "Return non-nil if the line that starts at point is in folded text.
That is, if it is invisible or continues a screen line."
  (let ((start (point))
        (end (pos-eol)))
    (or (save-excursion
          (while (and (<= (point) end) (not (eobp)) (invisible-p (point)))
            (goto-char (next-single-char-property-change
                        (point) 'invisible nil (min (1+ end) (point-max)))))
          (or (> (point) end) (and (eobp) (> (point) start))))
        (save-excursion
          (while (and (not (bobp)) (invisible-p (1- (point))))
            (goto-char (previous-single-char-property-change (point)
                                                             'invisible)))
          (not (bolp))))))

(defun multi-cursor--mark-outward (direction skip &optional symbols)
  "Add a cursor beyond the outermost one in DIRECTION, which is 1 or -1.
If the region is active, add it at the next match of its text, otherwise
on the next visible line.  If SKIP is non-nil, remove the outermost cursor.  If
SYMBOLS is non-nil, only whole symbols match, now and for later commands."
  (let ((outermost (multi-cursor--outermost direction))
        (symbols (or symbols multi-cursor--whole-symbols)))
    (when (and skip (not outermost))
      (user-error "No cursor to skip"))
    (save-excursion
      (if (use-region-p)
          (let ((regexp (multi-cursor--region-regexp symbols))
                (point-first (< (point) (mark)))
                (case-fold-search nil))
            (goto-char
             (if (> direction 0)
                 (max (region-end)
                      (if outermost (multi-cursor--end outermost) (point-min)))
               (min (region-beginning)
                    (if outermost (multi-cursor--start outermost)
                      (point-max)))))
            (unless (re-search-forward regexp nil t direction)
              (user-error "No more matches"))
            (if point-first
                (multi-cursor-add (match-beginning 0) (match-end 0))
              (multi-cursor-add (match-end 0) (match-beginning 0))))
        (let ((column (current-column)))
          (when outermost
            (goto-char (multi-cursor--point outermost)))
          (while (progn
                   (unless (and (zerop (forward-line direction))
                                (or (bolp) (< direction 0)))
                     (user-error "No more lines"))
                   (multi-cursor--line-hidden-p)))
          (move-to-column column)
          (multi-cursor-add (point)))))
    (when skip (multi-cursor--delete outermost))
    (multi-cursor-update)
    (setq multi-cursor--direction direction
          multi-cursor--whole-symbols symbols)))

(defun multi-cursor--mark-repeatedly (direction count &optional symbols)
  "Call `multi-cursor--mark-outward' with DIRECTION and SYMBOLS, COUNT times."
  (dotimes (_ count)
    (multi-cursor--mark-outward direction nil symbols)))

;;;###autoload
(defun multi-cursor-mark-next (count)
  "Add a cursor after the last one, at the next match of the region.
If the region is not active, add it on the next visible line.  The prefix
argument COUNT says how many cursors to add."
  (interactive "p")
  (multi-cursor--mark-repeatedly 1 count))

;;;###autoload
(defun multi-cursor-mark-previous (count)
  "Add a cursor before the first one, at the previous match of the region.
If the region is not active, add it on the previous visible line.  The
prefix argument COUNT says how many cursors to add."
  (interactive "p")
  (multi-cursor--mark-repeatedly -1 count))

;;;###autoload
(defun multi-cursor-mark-next-symbol (count)
  "Add a cursor after the last one, at the next symbol like the region.
If the region is not active, use the symbol at point.  Later commands such
as `multi-cursor-mark-next' also look for whole symbols only.  The prefix
argument COUNT says how many cursors to add."
  (interactive "p")
  (unless (use-region-p)
    (multi-cursor-call (lambda (_) (multi-cursor--mark-symbol))))
  (multi-cursor--mark-repeatedly 1 count t))

;;;###autoload
(defun multi-cursor-mark-previous-symbol (count)
  "Add a cursor before the first one, at the previous symbol like the region.
This is like `multi-cursor-mark-next-symbol', which see also for COUNT."
  (interactive "p")
  (unless (use-region-p)
    (multi-cursor-call (lambda (_) (multi-cursor--mark-symbol))))
  (multi-cursor--mark-repeatedly -1 count t))

;;;###autoload
(defun multi-cursor-skip-next ()
  "Move the last cursor to the next match of the region, or the next line."
  (interactive)
  (multi-cursor--mark-outward 1 t))

;;;###autoload
(defun multi-cursor-skip-previous ()
  "Move the first cursor to the previous match of the region, or line."
  (interactive)
  (multi-cursor--mark-outward -1 t))

;;;###autoload
(defun multi-cursor-skip ()
  "Move the last cursor to the next match of the region, or the next line.
If the last cursor was added before the others, move the first one to the
previous match or line."
  (interactive)
  (unless multi-cursor--jump
    (multi-cursor--fix-direction))
  (multi-cursor--mark-outward multi-cursor--direction t))

(defun multi-cursor--unmark (direction)
  "Remove the outermost cursor in DIRECTION, which is 1 or -1."
  (multi-cursor--delete (or (multi-cursor--outermost direction)
                            (user-error "No cursor to remove")))
  (multi-cursor-update))

;;;###autoload
(defun multi-cursor-unmark-next ()
  "Remove the last cursor after the main one."
  (interactive)
  (multi-cursor--unmark 1))

;;;###autoload
(defun multi-cursor-unmark-previous ()
  "Remove the first cursor before the main one."
  (interactive)
  (multi-cursor--unmark -1))

;;;###autoload
(defun multi-cursor-unmark ()
  "Remove the last cursor after the main one.
If the last cursor was added before the others, remove the first one.

After `multi-cursor-next-cursor' or `multi-cursor-previous-cursor', remove
the main cursor instead and go on to the next one in that direction."
  (interactive)
  (if multi-cursor--jump
      (progn
        (multi-cursor--delete (multi-cursor--cycle multi-cursor--jump))
        (multi-cursor-update))
    (multi-cursor--fix-direction)
    (multi-cursor--unmark multi-cursor--direction)))

(defvar-keymap multi-cursor-mark-more-map
  :doc "Keymap that is active after `multi-cursor-mark-more'."
  "<down>" #'multi-cursor-mark-more
  "<up>" #'multi-cursor-mark-more
  "<left>" #'multi-cursor-mark-more
  "<right>" #'multi-cursor-mark-more)

;;;###autoload
(defun multi-cursor-mark-more ()
  "Add a cursor like `multi-cursor-mark-next', then use the arrow keys.
\\`<down>' and \\`<up>' add a cursor in that direction.  \\`<right>' and \\`<left>'
act on the cursor that is outermost in the direction of the last one:
towards the end of the buffer they skip or remove the last cursor, and
towards the start they remove or skip the first one."
  (interactive)
  (let* ((direction (pcase last-command-event
                      ((or 'left 'right) multi-cursor--direction)
                      ('up -1)
                      (_ 1)))
         (forward (> direction 0)))
    (set-transient-map
     multi-cursor-mark-more-map nil nil
     (if forward
         "<down> marks next, <right> skips, <left> removes, <up> marks previous"
       "<up> marks previous, <left> skips, <right> removes, <down> marks next"))
    (pcase last-command-event
      ('left (if forward (multi-cursor-unmark-next)
               (multi-cursor-skip-previous)))
      ('right (if forward (multi-cursor-skip-next)
                (multi-cursor-unmark-previous)))
      (_ (multi-cursor--mark-outward direction nil)))))

(defun multi-cursor--mark-matches (regexp start end)
  "Make the matches of REGEXP between START and END the regions.
The main cursor stays at its match if it is at one, and otherwise moves to
the first match.  Return the number of cursors."
  (let ((case-fold-search nil)
        (point (point))
        (point-first (and (use-region-p) (< (point) (mark))))
        matches)
    (save-excursion
      (goto-char start)
      (while (re-search-forward regexp end t)
        (push (if point-first
                  (cons (match-beginning 0) (match-end 0))
                (cons (match-end 0) (match-beginning 0)))
              matches)
        (when (= (match-beginning 0) (match-end 0))
          (user-error "Empty match"))))
    (when matches
      (setq matches (nreverse matches))
      (multi-cursor--delete-all)
      (let ((main (or (assq point matches) (car matches))))
        (goto-char (car main))
        (set-marker (mark-marker) (cdr main))
        (activate-mark)
        ;; If the match is in invisible text, point has to stay there for
        ;; the region to be the match.
        (setq disable-point-adjustment t)
        (pcase-dolist (`(,point . ,mark) matches)
          (multi-cursor-add point mark)))
      (setq multi-cursor--direction 1))
    (multi-cursor-update)
    (length matches)))

;;;###autoload
(defun multi-cursor-mark-all ()
  "Add a cursor at all matches of the region in the buffer."
  (interactive)
  (unless (use-region-p)
    (user-error "The region is not active"))
  (let ((symbols multi-cursor--whole-symbols))
    (multi-cursor--mark-matches (multi-cursor--region-regexp symbols)
                                (point-min) (point-max))
    (setq multi-cursor--whole-symbols symbols)))

;;;###autoload
(defun multi-cursor-mark-all-in-region (start end text)
  "Replace the region from START to END by cursors at all matches of TEXT."
  (interactive
   (list (region-beginning) (region-end)
         (read-string "Mark all in region: ")))
  (when (string-empty-p text)
    (user-error "Nothing to mark"))
  (deactivate-mark)
  (when (zerop (multi-cursor--mark-matches (regexp-quote text) start end))
    (user-error "No match for %S" text)))

;;;###autoload
(defun multi-cursor-mark-all-dwim (arg)
  "Add cursors at all places like the region or the symbol at point.
Add them in the current defun first, and in the whole buffer if there are
no more there or if you repeat the command.  Without an active region,
mark the symbol at point where it is a whole symbol, and after the whole
buffer also where it is a part of others.

If the region has several lines, read a text and add cursors at its matches
in the region.  With prefix argument ARG, add one on each line instead."
  (interactive "P")
  (if (and (use-region-p) (not multi-cursor--cursors)
           (< (save-excursion (goto-char (region-beginning)) (pos-eol))
              (region-end)))
      (call-interactively (if arg #'multi-cursor-edit-lines
                            #'multi-cursor-mark-all-in-region))
    (let ((repeated multi-cursor--whole-symbols)
          (symbols (or multi-cursor--whole-symbols (not (use-region-p))))
          (count (1+ (length multi-cursor--cursors)))
          (defun-bounds (bounds-of-thing-at-point 'defun)))
      (unless (use-region-p)
        (multi-cursor--mark-symbol))
      (cl-flet ((mark-in (symbols start end)
                  (prog1 (<= (multi-cursor--mark-matches
                              (multi-cursor--region-regexp symbols) start end)
                             count)
                    (setq multi-cursor--whole-symbols
                          (and multi-cursor--cursors symbols)))))
        (and (or (null defun-bounds)
                 (not (<= (car defun-bounds) (region-beginning)
                          (region-end) (cdr defun-bounds)))
                 (mark-in symbols (car defun-bounds) (cdr defun-bounds)))
             (mark-in symbols (point-min) (point-max))
             repeated
             (mark-in nil (point-min) (point-max)))))))

;;;###autoload
(defun multi-cursor-edit-lines (&optional arg)
  "Add a cursor on each visible line of the region, in the column of point.
See `multi-cursor-edit-lines-short-lines' for lines that are too short.  With
prefix argument ARG, extend them with spaces and tabs as `indent-to' does,
or add no cursor there if ARG
is negative."
  (interactive "P")
  (unless (use-region-p)
    (user-error "The region is not active"))
  (let* ((column (current-column))
         (short-lines (cond ((null arg) multi-cursor-edit-lines-short-lines)
                            ((< (prefix-numeric-value arg) 0) 'ignore)
                            (t 'pad)))
         (up (< (point) (mark)))
         (last-line (copy-marker (save-excursion
                                   (goto-char (mark))
                                   ;; Leave out a line that the region
                                   ;; only touches.
                                   (pos-bol (if (and up (bolp)) 0 1))))))
    (deactivate-mark)
    (multi-cursor--delete-all)
    (multi-cursor--as-one-command
      (save-excursion
        (forward-line 0)
        (while (/= (point) last-line)
          (forward-line (if up 1 -1))
          (unless (multi-cursor--line-hidden-p)
            ;; `move-to-column' can move over folded text to a later line.
            (save-excursion
              (move-to-column column)
              (when (and (< (current-column) column) (eq short-lines 'pad))
                (indent-to column))
              (unless (and (< (current-column) column)
                           (eq short-lines 'ignore))
                (multi-cursor-add (point))))))))
    (setq multi-cursor--direction 1)
    (set-marker last-line nil)))

;;;###autoload
(defun multi-cursor-toggle-at-mouse (event)
  "Add a cursor where the mouse click EVENT is, or remove the one there."
  (interactive "e")
  (let* ((place (event-end event))
         (position (posn-point place)))
    (unless (and (windowp (posn-window place)) (integerp position)
                 (eq (window-buffer (posn-window place)) (current-buffer)))
      (user-error "Click into the text of the current buffer"))
    (let ((cursor (cl-find position multi-cursor--cursors
                           :key #'multi-cursor--point :test #'=)))
      (if cursor
          (multi-cursor--delete cursor)
        (multi-cursor-add position)
        (setq multi-cursor--direction (if (< position (point)) -1 1))))
    (multi-cursor-update)))

(defun multi-cursor--cycle (direction)
  "Exchange the main cursor and the next one in DIRECTION, 1 or -1.
Go on at the other end if there is none.  Ignore cursors outside the
accessible portion of the buffer.  Return the cursor that is now where the
main one was."
  (multi-cursor--check)
  (multi-cursor--sort)
  (let* ((order (seq-filter (lambda (cursor)
                              (or (null cursor)
                                  (multi-cursor--accessible-p cursor)))
                            (multi-cursor--in-order)))
         (order (if (> direction 0) order (nreverse order)))
         (cursor (or (cadr (memq nil order)) (car order)
                     (user-error "No other cursor in the narrowed buffer")))
         (active mark-active)
         (main (multi-cursor--exchange cursor)))
    ;; The cursor can be in invisible text.
    (setq disable-point-adjustment t)
    (multi-cursor-update)
    (unless (eq (not active) (not mark-active))
      (run-hooks (if active 'deactivate-mark-hook 'activate-mark-hook)))
    (unless (pos-visible-in-window-p)
      (recenter))
    (setq multi-cursor--jump direction)
    main))

;;;###autoload
(defun multi-cursor-next-cursor ()
  "Make the next cursor the main one, after the last one the first one."
  (interactive)
  (multi-cursor--cycle 1))

;;;###autoload
(defun multi-cursor-previous-cursor ()
  "Make the previous cursor the main one, before the first one the last one."
  (interactive)
  (multi-cursor--cycle -1))

;;; Commands for all cursors

(defun multi-cursor--check ()
  "Signal an error if there is only one cursor."
  (unless multi-cursor--cursors
    (user-error "There is only one cursor")))

;;;###autoload
(defun multi-cursor-align (&optional character)
  "Insert spaces before the cursors to put them all in the same column.
Interactively, with a prefix argument, read the CHARACTER to insert."
  (interactive (list (and current-prefix-arg (read-char "Align with: "))))
  (multi-cursor--check)
  (let ((column (current-column)))
    (save-excursion
      (dolist (cursor multi-cursor--cursors)
        (when (multi-cursor--accessible-p cursor)
          (goto-char (multi-cursor--point cursor))
          (setq column (max column (current-column))))))
    (multi-cursor-call
     (lambda (_)
       (insert (make-string (max 0 (- column (current-column)))
                            (or character ?\s)))))))

;;;###autoload
(defun multi-cursor-insert-numbers (start)
  "Insert increasing numbers at the cursors.
The first one is START, the prefix argument, or 0 without one."
  (interactive (list (if current-prefix-arg
                         (prefix-numeric-value current-prefix-arg)
                       0)))
  (multi-cursor--check)
  (multi-cursor-call
   (lambda (number) (insert (number-to-string (+ start number))))))

;;;###autoload
(defun multi-cursor-insert-letters (start)
  "Insert increasing letters at the cursors: a, b, ..., z, aa, ab, ...
START, the prefix argument, is the number of the first one, and a is 0."
  (interactive (list (if current-prefix-arg
                         (prefix-numeric-value current-prefix-arg)
                       0)))
  (multi-cursor--check)
  (multi-cursor-call
   (lambda (number)
     (let ((n (+ start number))
           (letters nil))
       (while (>= n 0)
         (push (+ ?a (% n 26)) letters)
         (setq n (1- (/ n 26))))
       (insert (apply #'string letters))))))

(defun multi-cursor--rearrange-regions (function)
  "Replace the texts of the active regions with what FUNCTION returns.
Its argument and its value are lists of the texts in buffer order."
  (multi-cursor--check)
  (let* ((main (multi-cursor--make-cursor))
         (cursors (progn
                    (multi-cursor--save main)
                    (sort (seq-filter (lambda (cursor)
                                        (and (multi-cursor--active cursor)
                                             (multi-cursor--accessible-p
                                              cursor)))
                                      (cons main multi-cursor--cursors))
                          #'multi-cursor--before-p)))
         (point-first (mapcar (lambda (cursor)
                                (< (multi-cursor--point cursor)
                                   (multi-cursor--mark cursor)))
                              cursors))
         (places (mapcar (lambda (cursor)
                           (cons (multi-cursor--start cursor)
                                 (multi-cursor--end cursor)))
                         cursors))
         (texts (mapcar (lambda (place)
                          (buffer-substring (car place) (cdr place)))
                        places))
         (shift 0))
    (unless (cdr cursors)
      (user-error "Fewer than two regions are active"))
    (cl-loop for (a b) on places
             when (and b (> (cdr a) (car b)))
             do (user-error "The regions overlap"))
    (multi-cursor--as-one-command
      (unwind-protect
          (atomic-change-group
            (setq places
                  (cl-loop
                   for (start . end) in places
                   for text in (funcall function texts)
                   do (goto-char (+ start shift))
                   (delete-region (point) (+ end shift))
                   (insert text)
                   (setq shift (- (point) end))
                   collect (cons (- (point) (length text)) (point)))))
        (cl-loop
         for cursor in cursors
         for (start . end) in places
         for reverse in point-first
         do (set-marker (multi-cursor--point cursor) (if reverse start end))
         (set-marker (multi-cursor--mark cursor) (if reverse end start)))
        (goto-char (multi-cursor--point main))
        (set-marker (mark-marker) (multi-cursor--mark main))
        (set-marker (multi-cursor--point main) nil)
        (set-marker (multi-cursor--mark main) nil)
        (setq deactivate-mark nil)))))

;;;###autoload
(defun multi-cursor-reverse-regions ()
  "Reverse the order of the texts of the regions."
  (interactive)
  (multi-cursor--rearrange-regions #'reverse))

;;;###autoload
(defun multi-cursor-sort-regions ()
  "Sort the texts of the regions alphabetically."
  (interactive)
  (multi-cursor--rearrange-regions #'sort))

;;;###autoload
(define-minor-mode multi-cursor-hide-unmatched-lines-mode
  "Hide the lines that are not near a cursor.
The option `multi-cursor-hide-unmatched-lines-context' says how many lines
around each cursor stay visible."
  :lighter " hide"
  (save-restriction
    (widen)
    (remove-overlays nil nil 'multi-cursor-hidden t))
  (when multi-cursor-hide-unmatched-lines-mode
    (if (null multi-cursor--cursors)
        (progn (setq multi-cursor-hide-unmatched-lines-mode nil)
               (user-error "There is only one cursor"))
      (let ((context multi-cursor-hide-unmatched-lines-context)
            (start (point-min)))
        (cl-flet ((hide (end)
                    (when (< start end)
                      (let ((overlay (make-overlay start end nil t)))
                        (overlay-put overlay 'multi-cursor-hidden t)
                        (overlay-put overlay 'invisible t)
                        (overlay-put overlay 'evaporate t)
                        (overlay-put overlay 'after-string "...\n")))))
          (save-excursion
            (dolist (position (sort (cons (point) (multi-cursor-positions))
                                    #'<))
              (goto-char position)
              (hide (pos-bol (- 1 context)))
              (setq start (max start (pos-bol (+ 2 context)))))
            (goto-char (point-max))
            (hide (point-max))))))))

(dolist (command
         '( multi-cursor-quit multi-cursor-mark-next multi-cursor-mark-previous
            multi-cursor-mark-next-symbol multi-cursor-mark-previous-symbol
            multi-cursor-toggle-at-mouse multi-cursor-next-cursor
            multi-cursor-previous-cursor
            multi-cursor-skip-next multi-cursor-skip-previous
            multi-cursor-unmark-next multi-cursor-unmark-previous
            multi-cursor-skip multi-cursor-unmark
            multi-cursor-mark-more multi-cursor-mark-all
            multi-cursor-mark-all-in-region multi-cursor-mark-all-dwim
            multi-cursor-edit-lines multi-cursor-align
            multi-cursor-insert-numbers multi-cursor-insert-letters
            multi-cursor-reverse-regions multi-cursor-sort-regions
            multi-cursor-hide-unmatched-lines-mode))
  (put command 'multi-cursor 'once))

(provide 'multi-cursor)

;;; multi-cursor.el ends here
