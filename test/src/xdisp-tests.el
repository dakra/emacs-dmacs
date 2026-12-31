;;; xdisp-tests.el --- tests for xdisp.c functions -*- lexical-binding: t -*-

;; Copyright (C) 2020-2026 Free Software Foundation, Inc.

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

;;; Code:

(require 'ert)
(require 'ert-x)

(defmacro xdisp-tests--in-minibuffer (&rest body)
  (declare (debug t) (indent 0))
  `(catch 'result
     (minibuffer-with-setup-hook
         (lambda ()
           (let ((redisplay-skip-initial-frame nil)
                 (executing-kbd-macro nil)) ;Don't skip redisplay
             (throw 'result (progn . ,body))))
       (let ((executing-kbd-macro t)) ;Force real minibuffer in `read-string'.
         (read-string "toto: ")))))

(ert-deftest xdisp-tests--minibuffer-resizing () ;; bug#43519
  (should
   (equal
    t
    (xdisp-tests--in-minibuffer
      (insert "hello")
      (let ((ol (make-overlay (point) (point)))
            (max-mini-window-height 1)
            (text (copy-sequence "askdjfhaklsjdfhlkasjdfhklasdhflkasdhflkajsdhflkashdfkljahsdlfkjahsdlfkjhasldkfhalskdjfhalskdfhlaksdhfklasdhflkasdhflkasdhflkajsdhklajsdgh")))
        ;; (save-excursion (insert text))
        ;; (sit-for 2)
        ;; (delete-region (point) (point-max))
        (put-text-property 0 1 'cursor t text)
        (overlay-put ol 'after-string text)
        (redisplay 'force)
        ;; Make sure we do the see "hello" text.
        (prog1 (equal (window-start) (point-min))
          ;; (list (window-start) (window-end) (window-width))
          (delete-overlay ol)))))))

(ert-deftest xdisp-tests--minibuffer-scroll () ;; bug#44070
  (let ((posns
         (xdisp-tests--in-minibuffer
           (let ((max-mini-window-height 4))
             (dotimes (_ 80) (insert "\nhello"))
             (goto-char (point-min))
             (redisplay 'force)
             (goto-char (point-max))
             ;; A simple edit like removing the last `o' shouldn't cause
             ;; the rest of the minibuffer's text to move.
             (list
              (progn (redisplay 'force) (window-start))
              (progn (delete-char -1)
                     (redisplay 'force) (window-start))
              (progn (goto-char (point-min)) (redisplay 'force)
                     (goto-char (point-max)) (redisplay 'force)
                     (window-start)))))))
    (should (equal (nth 0 posns) (nth 1 posns)))
    (should (equal (nth 1 posns) (nth 2 posns)))))

(ert-deftest xdisp-tests--window-text-pixel-size () ;; bug#45748
  (with-temp-buffer
    (insert "xxx")
    (switch-to-buffer (current-buffer))
    (let* ((char-width (frame-char-width))
           (size (window-text-pixel-size nil t t))
           (width-in-chars (/ (car size) char-width)))
      (should (equal width-in-chars 3)))))

(ert-deftest xdisp-tests--window-text-pixel-size-leading-space () ;; bug#45748
  (with-temp-buffer
    (insert " xx")
    (switch-to-buffer (current-buffer))
    (let* ((char-width (frame-char-width))
           (size (window-text-pixel-size nil t t))
           (width-in-chars (/ (car size) char-width)))
      (should (equal width-in-chars 3)))))

(ert-deftest xdisp-tests--window-text-pixel-size-trailing-space () ;; bug#45748
  (with-temp-buffer
    (insert "xx ")
    (switch-to-buffer (current-buffer))
    (let* ((char-width (frame-char-width))
           (size (window-text-pixel-size nil t t))
           (width-in-chars (/ (car size) char-width)))
      (should (equal width-in-chars 3)))))

(ert-deftest xdisp-tests--find-directional-overrides-case-1 ()
  (with-temp-buffer
    (insert "\
int main() {
  bool isAdmin = false;
  /*‮ }⁦if (isAdmin)⁩ ⁦ begin admins only */
  printf(\"You are an admin.\\n\");
  /* end admins only ‮ { ⁦*/
  return 0;
}")
    (goto-char (point-min))
    (should (eq (bidi-find-overridden-directionality (point-min) (point-max)
                                                     nil)
                46))))

(ert-deftest xdisp-tests--find-directional-overrides-case-2 ()
  (with-temp-buffer
    (insert "\
#define is_restricted_user(user)			\\
  !strcmp (user, \"root\") ? 0 :			\\
  !strcmp (user, \"admin\") ? 0 :			\\
  !strcmp (user, \"superuser‮⁦? 0 : 1⁩ ⁦\")⁩‬

int main () {
  printf (\"root: %d\\n\", is_restricted_user (\"root\"));
  printf (\"admin: %d\\n\", is_restricted_user (\"admin\"));
  printf (\"superuser: %d\\n\", is_restricted_user (\"superuser\"));
  printf (\"luser: %d\\n\", is_restricted_user (\"luser\"));
  printf (\"nobody: %d\\n\", is_restricted_user (\"nobody\"));
}")
    (goto-char (point-min))
    (should (eq (bidi-find-overridden-directionality (point-min) (point-max)
                                                     nil)
                138))))

(ert-deftest xdisp-tests--find-directional-overrides-case-3 ()
  (with-temp-buffer
    (insert "\
#define is_restricted_user(user)			\\
  !strcmp (user, \"root\") ? 0 :			\\
  !strcmp (user, \"admin\") ? 0 :			\\
  !strcmp (user, \"superuser‮⁦? '#' : '!'⁩ ⁦\")⁩‬

int main () {
  printf (\"root: %d\\n\", is_restricted_user (\"root\"));
  printf (\"admin: %d\\n\", is_restricted_user (\"admin\"));
  printf (\"superuser: %d\\n\", is_restricted_user (\"superuser\"));
  printf (\"luser: %d\\n\", is_restricted_user (\"luser\"));
  printf (\"nobody: %d\\n\", is_restricted_user (\"nobody\"));
}")
    (goto-char (point-min))
    (should (eq (bidi-find-overridden-directionality (point-min) (point-max)
                                                     nil)
                138))))

(ert-deftest test-get-display-property ()
  (with-temp-buffer
    (insert (propertize "foo" 'face 'bold 'display '(height 2.0)))
    (should (equal (get-display-property 2 'height) 2.0)))
  (with-temp-buffer
    (insert (propertize "foo" 'face 'bold 'display '((height 2.0)
                                                     (space-width 2.0))))
    (should (equal (get-display-property 2 'height) 2.0))
    (should (equal (get-display-property 2 'space-width) 2.0)))
  (with-temp-buffer
    (insert (propertize "foo bar" 'face 'bold
                        'display '[(height 2.0)
                                   (space-width 20)]))
    (should (equal (get-display-property 2 'height) 2.0))
    (should (equal (get-display-property 2 'space-width) 20))))

(ert-deftest xdisp-tests-sigterm-during-redisplay ()
  "A signal that arrives during redisplay runs `kill-emacs-hook' later."
  (skip-when (eq system-type 'windows-nt))
  (ert-with-temp-file file
    (let* ((process-environment (cons "TERM=xterm" process-environment))
           (form `(progn
                    (add-hook 'kill-emacs-hook
                              (lambda ()
                                (write-region
                                 (if (memq 'signal-process
                                           (mapcar #'cadr (backtrace-frames)))
                                     "in handler" "later")
                                 nil ,file)))
                    (setq mode-line-format
                          '(:eval (signal-process (emacs-pid) 'SIGTERM)))
                    (redisplay t)))
           (process (make-process
                     :name "redisplay" :connection-type 'pty
                     :command (list (expand-file-name invocation-name
                                                      invocation-directory)
                                    "-Q" "-nw" "--eval"
                                    (prin1-to-string form)))))
      (with-timeout (30 (delete-process process) (ert-fail "Timeout"))
        (while (process-live-p process)
          (accept-process-output process 0.1)))
      (should (eq (process-status process) 'exit))
      (should (equal (with-temp-buffer (insert-file-contents file)
                                       (buffer-string))
                     "later")))))

(ert-deftest test-messages-buffer-name ()
  (should
   (equal
    (let ((messages-buffer-name "test-message"))
      (message "foo")
      (with-current-buffer messages-buffer-name
        (buffer-string)))
    "foo\n")))

(ert-deftest xdisp-test-format-mode-line ()
  ;; 'format-mode-line' returns an empty string with no properties in
  ;; noninteractive sessions.
  (skip-when noninteractive)
  (with-temp-buffer
    (insert (format-mode-line " " t))
    (should (equal (buffer-string) #(" " 0 1 (face mode-line-active)))))
  (with-temp-buffer
    (insert (format-mode-line
             (propertize "x" 'face 'bold-italic)
             1200000000000000000000000000))
    (should (null (get-text-property 1 'face))))
  (should
   (equal
    (text-properties-at
     0
     (format-mode-line '((:propertize "Hello!" face bold)) 'mode-line))
    (list 'face '(bold mode-line) 'mode-line-elt-no 3)))
  (with-temp-buffer
    ;; This test is due to Markus Triska <triska@metalevel.at>.
    (let ((m1 (format-mode-line mode-line-format nil))
	  (m2 (format-mode-line mode-line-format 'default))
	  s1 s2)
      (font-lock-mode 0)
      (insert "\n")
      (insert m1)
      (setq s1 (buffer-text-pixel-size))
      (erase-buffer)
      (insert "\n")
      (insert m2)
      (setq s2 (buffer-text-pixel-size))
      (should (equal m1 m2))
      (should (equal s1 s2)))))

(ert-deftest xdisp-test-buffer-text-pixel-size ()
  "Test handling of invalid/killed buffers in `buffer-text-pixel-size'."
  (should (buffer-text-pixel-size "*scratch*"))
  (should (equal (should-error (buffer-text-pixel-size "no-such-buffer"))
                 '(error "No buffer named no-such-buffer")))
  (kill-buffer "*scratch*")
  (should-error (buffer-text-pixel-size "*scratch*")))

(defmacro xdisp-tests--with-hidden-lines (nlines noise &rest body)
  "Run BODY in a window with a buffer that has NLINES lines to hide.
The buffer is \"head\", NLINES lines of 50 characters and \"tail\".
BODY can use the variable `end', the position after the last of the
NLINES lines.  If NOISE is non-nil, the `face' property changes on
every one of these lines."
  (declare (indent 2) (debug t))
  `(save-window-excursion
     (with-temp-buffer
       (insert "head\n")
       (dotimes (i ,nlines)
         (insert (make-string 49 ?x) "\n")
         (when ,noise
           (put-text-property (- (point) 50) (point)
                              'face (if (= (% i 2) 0) 'bold 'italic))))
       (let ((end (point)))
         (insert "tail\n")
         (setq-local truncate-lines t)
         (set-window-buffer nil (current-buffer))
         ,@body))))

(defun xdisp-tests--text-size (from to)
  "Return the size of the text from FROM to TO in character cells.
The value is a cons (COLUMNS . LINES)."
  (let ((size (window-text-pixel-size nil from to)))
    (cons (/ (car size) (frame-char-width))
          (/ (cdr size) (frame-char-height)))))

(ert-deftest xdisp-tests--hidden-lines ()
  "Test the size of text with hidden lines.
The hidden text ends with a newline, so \"head\" and \"tail\" are on
one screen line."
  (pcase-dolist
      (`(,name ,hide ,all ,tail)
       `((text
          ,(lambda (beg end) (put-text-property beg end 'invisible t))
          (8 . 1) (8 . 1))
         (overlay
          ,(lambda (beg end)
             (overlay-put (make-overlay beg end) 'invisible t))
          (8 . 1) (8 . 1))
         (two-values
          ,(lambda (beg end)
             (put-text-property beg 480 'invisible 'foo)
             (overlay-put (make-overlay 480 end) 'invisible 'bar))
          (8 . 1) (8 . 1))
         (ellipsis
          ,(lambda (beg end)
             (setq buffer-invisibility-spec '((foo . t)))
             (put-text-property beg end 'invisible 'foo))
          (11 . 1) (11 . 1))
         (not-in-spec
          ,(lambda (beg end)
             (setq buffer-invisibility-spec '((foo . t)))
             (put-text-property beg end 'invisible 'bar))
          (49 . 22) (4 . 1))
         (this-window
          ,(lambda (beg end)
             (let ((ov (make-overlay beg end)))
               (overlay-put ov 'invisible t)
               (overlay-put ov 'window (selected-window))))
          (8 . 1) (8 . 1))
         (other-window
          ,(lambda (beg end)
             (let ((ov (make-overlay beg end)))
               (overlay-put ov 'invisible t)
               (overlay-put ov 'window (minibuffer-window))))
          (49 . 22) (4 . 1))))
    (dolist (noise '(nil t))
      (ert-info ((format "%s, noise %s" name noise))
        (xdisp-tests--with-hidden-lines 20 noise
          (funcall hide 5 end)
          (should (equal (xdisp-tests--text-size 1 (point-max)) all))
          ;; The width includes the text before the position on its
          ;; screen line.
          (should (equal (xdisp-tests--text-size (+ end 2) (point-max)) tail))
          (goto-char (+ end 2))
          (should (= (line-pixel-height) (frame-char-height))))))))

(defun xdisp-tests--min-time (function)
  "Return the shortest of five timings of a call of FUNCTION, in seconds."
  (let ((best most-positive-fixnum))
    (dotimes (_ 5)
      (let ((start (float-time)))
        (funcall function)
        (setq best (min best (- (float-time) start)))))
    best))

(ert-deftest xdisp-tests--hidden-lines-cost ()
  "Test the cost of crossing hidden lines in the display code.
`window-text-pixel-size' over hidden lines must not take much longer
than a search for the end of their `invisible' property, although
`face' changes on every hidden line.  `line-pixel-height' after
hidden lines, which goes back to the start of the screen line, must
not depend on their number."
  :tags '(:expensive-test)
  (xdisp-tests--with-hidden-lines 20000 t
    (put-text-property 5 end 'invisible t)
    (should (< (xdisp-tests--min-time
                (lambda ()
                  (window-text-pixel-size nil 1 (point-max))))
               (* 4 (xdisp-tests--min-time
                     (lambda ()
                       (next-single-property-change 5 'invisible)))))))
  (let ((times
         (mapcar (lambda (nlines)
                   (xdisp-tests--with-hidden-lines nlines nil
                     (put-text-property 5 end 'invisible t)
                     (goto-char (+ end 2))
                     (xdisp-tests--min-time
                      (lambda ()
                        (dotimes (_ 100)
                          (ignore (line-pixel-height)))))))
                 '(1000 100000))))
    (should (< (cadr times) (* 20 (car times))))))

(ert-deftest xdisp-tests--bidi-overridden-current-buffer ()
  "`bidi-find-overridden-directionality' keeps the current buffer."
  (let ((redisplay--inhibit-bidi nil)
        (other (generate-new-buffer " *other*")))
    (unwind-protect
        (with-temp-buffer
          (let ((buffer (current-buffer)))
            (bidi-find-overridden-directionality 1 1 other)
            (should (eq (current-buffer) buffer))
            (should-error (bidi-find-overridden-directionality 1 9 other))
            (should (eq (current-buffer) buffer))
            (with-current-buffer other (insert "abc\ndef"))
            (should-not (bidi-find-overridden-directionality 1 8 other))
            (should (eq (current-buffer) buffer))))
      (kill-buffer other))))

(ert-deftest xdisp-tests--line-prefix-from-fontification ()
  "The prefix of a line is the one that its fontification sets."
  (dolist (test '((nil "xxx" 4) ("xxx" nil 1)))
    (with-temp-buffer
      (insert "\na\n")
      (when (car test)
        (put-text-property 2 3 'line-prefix (car test)))
      (setq-local fontification-functions
                  (list (lambda (start)
                          (when (= start 2)
                            (put-text-property 2 3 'line-prefix (cadr test)))
                          (put-text-property start (1+ start) 'fontified t))))
      (save-window-excursion
        (set-window-buffer nil (current-buffer))
        (should (= (car (window-text-pixel-size nil 1 (point-max)))
                   (caddr test)))))))

(ert-deftest xdisp-tests--tab-after-wrapped-character ()
  "A TAB after a double-width character that did not fit on the line above.
The line above is one column shorter than others then."
  (let ((coding (terminal-coding-system)))
    (set-terminal-coding-system 'utf-8)
    (unwind-protect
        (with-temp-buffer
          ;; The TAB ends at column 10 of the second line, so one character
          ;; is on the third.
          (insert (make-string (- (window-width) 2) ?a) "漢b\t"
                  (make-string (- (window-width) 10) ?b))
          (save-window-excursion
            (set-window-buffer nil (current-buffer))
            (should (= (cdr (xdisp-tests--text-size 1 (point-max))) 3))))
      (set-terminal-coding-system coding))))

(ert-deftest xdisp-tests--character-after-wrap-prefix ()
  "A screen line has at least one character after its `wrap-prefix'.
If the prefix is wider than the line, the rest of the text is truncated."
  (let ((width (1- (window-width))))
    (pcase-dolist (`(,text ,prefix ,lines)
                   `(("\tb" 10 3) ("abc\nd" ,(1+ width) 3) ("漢字" ,width 3)))
      (with-temp-buffer
        (setq tab-width width
              wrap-prefix `(space :width ,prefix))
        (insert (make-string width ?a) text)
        (save-window-excursion
          (set-window-buffer nil (current-buffer))
          (should (= (cdr (xdisp-tests--text-size 1 (point-max)))
                     lines)))))))

(ert-deftest xdisp-tests--display-vector-after-wrap-prefix ()
  "A `wrap-prefix' does not restart the display of a control character."
  (let ((width (1- (window-width))))
    ;; Here "A" and the text after it fill the second line.  With "^" they
    ;; do not fit.
    (pcase-dolist (`(,prefix ,rest ,lines)
                   `((10 ,(- width 11) 2) (,(1- width) 1 3)))
      (with-temp-buffer
        (setq wrap-prefix (make-string prefix ?-))
        (insert (make-string (1- width) ?a) "\C-a" (make-string rest ?b))
        (save-window-excursion
          (set-window-buffer nil (current-buffer))
          (should (= (cdr (xdisp-tests--text-size 1 (point-max)))
                     lines)))))))

(ert-deftest xdisp-tests--ellipsis-after-wrap-prefix ()
  "An ellipsis that begins a screen line follows the `wrap-prefix'."
  (let ((width (1- (window-width))))
    (with-temp-buffer
      (setq buffer-invisibility-spec '((hidden . t))
            wrap-prefix "--")
      (insert (make-string width ?a) (propertize "x" 'invisible 'hidden)
              ;; Without the ellipsis, this fits on the second line.
              (make-string (- width 4) ?b))
      (save-window-excursion
        (set-window-buffer nil (current-buffer))
        (should (= (cdr (xdisp-tests--text-size 1 (point-max))) 3))))))

(ert-deftest xdisp-tests--mirrored-special-glyphs ()
  "Special glyphs can have a face and a character with a mirror image."
  (dolist (slot '(wrap truncation))
    (let ((standard-display-table (make-display-table))
          (redisplay-skip-initial-frame nil)
          (auto-hscroll-mode nil))
      (set-display-table-slot standard-display-table slot
                              (make-glyph-code ?\( 'error))
      (with-temp-buffer
        (setq truncate-lines (eq slot 'truncation)
              bidi-paragraph-direction 'right-to-left)
        (insert (make-string (* 2 (window-width)) ?a))
        (goto-char (point-min))
        (save-window-excursion
          (set-window-buffer nil (current-buffer))
          (should (redisplay t))
          (should (= (cdr (xdisp-tests--text-size 1 (point-max)))
                     (if truncate-lines 1 3))))))))

(ert-deftest xdisp-tests--text-size-after-long-string ()
  "The end of a buffer can follow a string longer than the buffer."
  (dolist (prop '((line-prefix "> ") (display "x\ny")))
    (with-temp-buffer
      (insert "ab\n")
      (overlay-put (make-overlay 1 (point-max)) 'before-string
                   (concat "c1\n" (apply #'propertize "c2\nc3\nc4\n" prop)))
      (save-window-excursion
        (set-window-buffer nil (current-buffer))
        (should (equal (xdisp-tests--text-size (point-max) (point-max))
                       '(0 . 0)))))))

(defun xdisp-tests--on-terminal (form)
  "Return the value of FORM in an Emacs that displays on a terminal."
  (when (eq system-type 'windows-nt)
    (ert-skip "Needs a pseudo-terminal"))
  (ert-with-temp-file file
    (let* ((process-environment (cons "TERM=vt100" process-environment))
           (process
            (make-process
             :name "terminal" :connection-type 'pty :noquery t
             :command
             (list (expand-file-name invocation-name invocation-directory)
                   "-Q" "-nw" "--eval"
                   (prin1-to-string
                    `(progn (write-region (prin1-to-string ,form) nil ,file)
                            (kill-emacs)))))))
      (with-timeout (30 (delete-process process))
        (while (process-live-p process)
          (accept-process-output process 0.1))))
    (with-temp-buffer
      (insert-file-contents file)
      (read (current-buffer)))))

(ert-deftest xdisp-tests--position-of-display-string ()
  "The position of a display string is the one of its first character."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(let (positions)
        (switch-to-buffer "test")
        (setq buffer-invisibility-spec '((fold . t)))
        (insert "* one\ntext\ntext\n"
                (propertize "*" 'display "o") " two\n"
                (propertize "* three" 'line-prefix "  "))
        (put-text-property 6 16 'invisible 'fold)
        (put-text-property (- (point) 7) (- (point) 6) 'display "o")
        (goto-char (point-min))
        (while (re-search-forward "^\\*" nil t)
          (push (posn-col-row (posn-at-point (match-beginning 0))) positions))
        (nreverse positions)))
    '((0 . 0) (0 . 1) (2 . 2)))))

(ert-deftest xdisp-tests--position-of-display-vector ()
  "The position of a character is right if a display table replaces it."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(let (positions)
        (switch-to-buffer "test")
        (setq buffer-display-table (make-display-table))
        (aset buffer-display-table ?x (vector ?< ?>))
        (insert (propertize "x\nxx" 'line-prefix "--"))
        (dolist (pos '(1 3 4))
          (push (posn-col-row (posn-at-point pos)) positions))
        (nreverse positions)))
    '((2 . 0) (2 . 1) (4 . 1)))))

(ert-deftest xdisp-tests--motion-up-over-hidden-text ()
  "Moving up by several screen lines, some of which have hidden text."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(let ((rows (list 1)) wrong)
        (switch-to-buffer "test")
        (dotimes (i 8)
          (dotimes (_ (* 3 (1+ i)))
            (insert (propertize (make-string 50 ?h) 'invisible t)
                    "a link and more text "))
          (insert "\nshort\n")
          (insert (propertize (apply #'concat (make-list 99 "line\n"))
                              'invisible t)))
        (goto-char (point-min))
        (while (and (= (vertical-motion 1) 1) (/= (point) (car rows)))
          (push (point) rows))
        (while rows
          (dolist (n '(1 2 3 5))
            (when (nth n rows)
              (goto-char (car rows))
              (vertical-motion (- n))
              (unless (or (= (point) (nth n rows))
                          (= (next-single-char-property-change
                              (min (point) (nth n rows)) 'invisible)
                             (max (point) (nth n rows))))
                (push (list (car rows) n (point) (nth n rows)) wrong))))
          (pop rows))
        wrong))
    nil)))

(ert-deftest xdisp-tests--motion-up-after-tab-at-edge ()
  "Moving up from a screen line that follows a tab or wide space."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(let (wrong)
        (switch-to-buffer "test")
        (dolist (space (list "\t" (propertize " " 'display '(space :width 8))))
          (dolist (wrap '(nil t))
            (setq word-wrap wrap)
            (erase-buffer)
            (insert "one\ntwo\nthree\n"
                    (make-string (- (window-max-chars-per-line) 3) ?a)
                    space "second row\nend\n")
            (dolist (n '(1 2 3))
              (goto-char (- (point-max) 9))
              (vertical-motion (- n))
              (unless (and (bolp) (= (line-number-at-pos) (- 5 n)))
                (push (list space wrap n (point)) wrong)))))
        wrong))
    nil)))

(ert-deftest xdisp-tests--motion-up-one-line-over-tab ()
  "Moving up by one screen line that ends in a tab or wide space."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(let ((wide (propertize " " 'display '(space :width 12))) wrong)
        (switch-to-buffer "test")
        (dolist (text (list "\t" wide
                            (concat (propertize "x\n" 'invisible t) "\t")
                            (concat wide (propertize "D" 'display "disp"))))
          (erase-buffer)
          (insert "one\n" (make-string (- (window-max-chars-per-line) 4) ?a)
                  text "second\n")
          (goto-char (- (point-max) 3))
          (let ((lines (vertical-motion -1)))
            (unless (and (= lines -1) (= (point) 5))
              (push (list text lines (point)) wrong))))
        wrong))
    nil)))

(ert-deftest xdisp-tests--motion-up-in-truncated-hidden-text ()
  "Moving up by one of the long truncated lines that start with hidden text."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(progn
        (switch-to-buffer "test")
        (setq truncate-lines t)
        (dotimes (_ 20)
          (insert (propertize "H" 'invisible t) (make-string 700 ?x) "\n"))
        (goto-char (point-min))
        (forward-line 9)
        (forward-char 300)
        (let ((lines (vertical-motion -1)))
          (list lines (line-number-at-pos)))))
    '(-1 9))))

(ert-deftest xdisp-tests--scroll-down-in-truncated-hidden-text ()
  "Scrolling by one line if long truncated lines start with hidden text."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(progn
        (switch-to-buffer "test")
        (setq truncate-lines t)
        (dotimes (_ 100)
          (insert (propertize "H" 'invisible t) (make-string 700 ?x) "\n"))
        (goto-char (point-min))
        (forward-line 79)
        (forward-char 1)
        (recenter 0)
        (redisplay t)
        (scroll-down 1)
        (line-number-at-pos (window-start))))
    79)))

(ert-deftest xdisp-tests--motion-up-without-text-width ()
  "Moving up returns in a window whose margins leave no room for text."
  (should
   (integerp
    (xdisp-tests--on-terminal
     '(progn
        (switch-to-buffer "test")
        (insert "abc def ghi\nabc\n")
        (setq truncate-partial-width-windows nil)
        (set-window-margins nil 30 30)
        (split-window-right 61)
        (goto-char 10)
        (vertical-motion -1))))))

(ert-deftest xdisp-tests--motion-up-below-string-lines ()
  "Moving up below strings of one or two lines, also with hidden text."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(let (wrong)
        (switch-to-buffer "test")
        (dolist (string '("lens\n" "two\nlines\n"))
          (dolist (prop '(before-string after-string))
            (dolist (hidden '("**" "[[link][" ""))
              (dolist (above (list "one" "" (make-string 300 ?a)))
                (erase-buffer)
                (remove-overlays)
                (insert "first\n" above "\n")
                (let ((start (point)))
                  (insert (propertize hidden 'invisible t) "aaaaa\nend\n")
                  (dolist (pos (list 7 start))
                    (overlay-put (make-overlay pos pos) prop string))
                  (dolist (n '(2 4))
                    (goto-char (+ start (length hidden) n))
                    (let ((lines (vertical-motion -1)))
                      (unless (and (= lines -1)
                                   (<= (max 7 (- start 100)) (point) (1- start)))
                        (push (list string prop hidden (length above) n
                                    lines (point))
                              wrong)))))))))
        wrong))
    nil)))

(ert-deftest xdisp-tests--motion-down-after-hidden-text ()
  "A string in a line that starts with invisible text takes space once."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(let (ends)
        (switch-to-buffer "test")
        (insert (propertize "**" 'invisible t) (make-string 200 ?a))
        (overlay-put (make-overlay 13 13) 'after-string "string")
        (dolist (pos '(1 3 20))
          (goto-char pos)
          (vertical-motion 1)
          (push (- (point) (window-max-chars-per-line)) ends))
        ends))
    '(-3 -3 -3))))

(ert-deftest xdisp-tests--motion-up-over-lines-as-strings ()
  "Moving up over lines that overlays show as strings."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(let (positions)
        (switch-to-buffer "test")
        (dolist (last '("C\n" ""))
          (erase-buffer)
          (remove-overlays)
          (insert "a\nb\nc\nd\ne\n")
          (overlay-put (make-overlay 3 5) 'display "B\n")
          (overlay-put (make-overlay 5 7) 'display last)
          (overlay-put (make-overlay 7 9) 'display "D\n")
          (dotimes (_ 6)
            (push (point) positions)
            (vertical-motion -1)))
        (nreverse positions)))
    '(11 9 7 5 3 1 11 9 5 3 1 1))))

(ert-deftest xdisp-tests--string-in-hidden-line ()
  "Motion over a line that selective display hides and that has a string."
  (should
   (equal
    (xdisp-tests--on-terminal
     '(let (lines)
        (switch-to-buffer "test")
        (insert "one\nabc\n  hidden\ndef\nghi\njkl\n")
        (overlay-put (make-overlay 12 12) 'before-string "a note\n")
        (setq selective-display 1)
        (goto-char (point-min))
        (redisplay t)
        (dotimes (_ 5)
          (vertical-motion 1)
          (push (line-number-at-pos) lines))
        (cons (count-screen-lines) (nreverse lines))))
    '(5 2 4 5 6 7))))

;;; xdisp-tests.el ends here
