;;; query-replace-live-tests.el --- Tests for query-replace-live.el  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Free Software Foundation, Inc.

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
(require 'cl-lib)
(require 'multi-cursor)
(require 'query-replace-live)

(defvar query-replace-live-tests--seen nil
  "What the prompt showed each time that <f9> was typed, last one first.
Each element is a list (PROMPT INPUT MATCHES), and an element of MATCHES
is a list (BEG END TEXT) with the text shown instead of the match.")

(defun query-replace-live-tests--look ()
  "Record what the prompt shows."
  (interactive)
  (query-replace-live--update)
  (push (list (substring-no-properties
               (overlay-get query-replace-live--prompt-overlay 'display))
              (minibuffer-contents-no-properties)
              (sort (mapcar (lambda (overlay)
                              (list (overlay-start overlay)
                                    (overlay-end overlay)
                                    (when-let* ((text (or (overlay-get overlay 'display)
                                                          (overlay-get overlay 'before-string))))
                                      (substring-no-properties text))))
                            query-replace-live--overlays)))
        query-replace-live-tests--seen))

(defmacro query-replace-live-tests--with (text &rest body)
  "Evaluate BODY in a buffer with TEXT, with point at the \"|\" in TEXT."
  (declare (indent 1) (debug t))
  `(ert-with-test-buffer ()
     (save-window-excursion
       (set-window-buffer nil (current-buffer))
       (let ((query-replace-live t)
             (query-replace-whole-buffer nil)
             (query-replace-show-preview 'replacement-only)
             (query-replace-highlight-submatches nil)
             (query-replace-defaults nil)
             (query-replace-history nil)
             (query-replace-from-to-separator " -> ")
             (query-replace-live-tests--seen nil)
             (search-pcre nil)
             (case-fold-search t)
             (search-upper-case t)
             (case-replace t)
             (transient-mark-mode t)
             (kill-ring nil)
             (interprogram-paste-function nil)
             (interprogram-cut-function nil)
             (command-history nil)
             (inhibit-message t)
             (map (make-sparse-keymap)))
         (query-replace-live-tests--set ,text)
         (set-keymap-parent map global-map)
         (keymap-set map "<f9>" #'query-replace-live-tests--look)
         (keymap-set map "C-c s" #'replace-string)
         (keymap-set map "C-c r" #'replace-regexp)
         (unwind-protect
             (progn
               (use-global-map map)
               ,@body)
           (use-global-map global-map))))))

(defun query-replace-live-tests--set (text)
  "Replace the buffer contents with TEXT and move point to the \"|\" in it."
  (erase-buffer)
  (insert text)
  (goto-char (point-min))
  (when (search-forward "|" nil t)
    (delete-char -1)))

(defun query-replace-live-tests--run (keys &optional text)
  "Run KEYS and return the buffer contents, which are TEXT before that."
  (when text
    (query-replace-live-tests--set text))
  (execute-kbd-macro (kbd keys))
  (buffer-string))

(defun query-replace-live-tests--error (keys command)
  "Return the message of the error that COMMAND signals after KEYS, or nil."
  (let ((message nil))
    (keymap-global-set "<f8>" (lambda ()
                                (interactive)
                                (condition-case err
                                    (call-interactively command)
                                  (user-error (setq message (cadr err))))))
    (query-replace-live-tests--run (concat keys " <f8> C-g"))
    message))

(defun query-replace-live-tests--prompt ()
  "Return the last prompt recorded."
  (caar query-replace-live-tests--seen))

(ert-deftest query-replace-live-tests-basic ()
  (query-replace-live-tests--with ""
    (pcase-dolist (`(,text ,keys ,result)
                   '(("foo bar foo" "M-% foo RET x RET y n" "x bar foo")
                     ("foo bar foo" "M-% foo RET x RET !" "x bar x")
                     ("foo bar foo" "C-c s foo RET x RET" "x bar x")
                     ("foo |bar foo" "C-c s foo RET x RET" "foo bar x")
                     ("foo |bar foo" "M-- C-c s foo RET x RET" "x bar foo")
                     ("foo foob" "C-u C-c s foo RET x RET" "x foob")
                     ("foo bar foo" "C-c s foo RET RET" " bar ")
                     ("a.b aab" "C-c s a.b RET x RET" "x aab")
                     ("a.b aab" "C-c r a.b RET {\\&} RET" "{a.b} {aab}")
                     ("abc" "C-c r [a-c] RET \\,(upcase SPC \\&)\\# RET"
                      "A0B1C2")
                     ;; An empty input without a default.
                     ("aaa" "C-c r RET 1 RET" "1a1a1a")))
      (should (equal (query-replace-live-tests--run keys text) result))
      (setq query-replace-defaults nil))))

(ert-deftest query-replace-live-tests-fields ()
  (query-replace-live-tests--with "foo bar foo"
    ;; TAB goes to the other field, also before there is a replacement.
    (query-replace-live-tests--run "M-% fo TAB xy TAB o <f9> C-g")
    (should (equal (cadar query-replace-live-tests--seen) "foo xy"))
    ;; These only see one field.
    (query-replace-live-tests--run "M-% foo RET xy TAB C-a C-k bar RET !")
    (should (equal (buffer-string) "foo xy foo"))
    (should (equal (query-replace-live-tests--run
                    "M-% foo RET xy TAB C-a C-e d RET !" "foo food")
                   "foo xy"))
    (should (equal (query-replace-live-tests--run
                    "M-% foo RET xy C-a C-a C-e C-a z C-e z RET !" "foo")
                   "zxyz"))
    (should (equal (query-replace-live-tests--run
                    "M-% foo RET C-a C-e x C-a C-k RET !" "foo")
                   ""))
    (should (equal (query-replace-live-tests--run
                    "M-% foo RET xy C-a C-d TAB C-a C-d RET !" "oo foo")
                   "y fy"))
    ;; RET asks for a replacement only once.
    (should (equal (query-replace-live-tests--run
                    "M-% foo RET x TAB RET !" "foo")
                   "x"))))

(ert-deftest query-replace-live-tests-switches ()
  (query-replace-live-tests--with ""
    (pcase-dolist (`(,text ,keys ,prompt ,result)
                   '(("a.b aab" "C-c s M-s r a.b <f9> RET x RET"
                      "Replace regexp: " "x x")
                     ("a.b aab" "C-c r M-s r a.b <f9> RET x RET"
                      "Replace string: " "x aab")
                     ("foo foob" "C-c s M-s w foo <f9> RET x RET"
                      "Replace word string: " "x foob")
                     ("foo Foo" "C-c s M-s c foo <f9> RET x RET"
                      "Replace case-sensitive string: " "x Foo")
                     ("foo Foo" "C-c s Foo M-s c <f9> RET x RET"
                      "Replace case-insensitive string: " "x X")
                     ("a  b" "C-c s M-s l a SPC b <f9> RET x RET"
                      "Replace lax-whitespace string: " "x")
                     ("foo |foo foo" "C-c s M-s d foo <f9> RET x RET"
                      "Replace backward string: " "x foo foo")
                     ("foo |foo foo" "C-c s M-s SPC foo <f9> RET x RET"
                      "Replace string in buffer: " "x x x")
                     ("foo foo" "C-c s M-s q foo <f9> RET x RET n y"
                      "Query replace: " "foo x")
                     ("foo foo" "M-% M-s q foo <f9> RET x RET"
                      "Replace string: " "x x")
                     ;; The key that opened the prompt does the same.
                     ("foo |foo" "C-c s C-c s SPC foo <f9> RET x RET"
                      "Replace string in buffer: " "x x")
                     ("foo |foo" "M-% M-% SPC foo <f9> RET x RET !"
                      "Query replace in buffer: " "x x")
                     ;; Words and regexps exclude each other.
                     ("foo foob" "C-c r M-s w foo <f9> RET x RET"
                      "Replace word string: " "x foob")
                     ("foo foob" "C-c s M-s w M-s r fo+ <f9> RET x RET"
                      "Replace regexp: " "x xb")))
      (should (equal (query-replace-live-tests--run keys text) result))
      (should (equal (query-replace-live-tests--prompt) prompt))
      (setq query-replace-defaults nil))))

(ert-deftest query-replace-live-tests-opening-key ()
  "Keys that mean something in the prompt keep their meaning."
  (query-replace-live-tests--with ""
    (dolist (key '("C-s r" "RET" "x" "o y" "C-c C-c"))
      (let ((map (make-sparse-keymap)))
        (use-local-map map)
        (keymap-set map key #'replace-string)
        (should (equal (query-replace-live-tests--run
                        (concat key " foo RET x RET") "foo")
                       "x"))))
    (use-local-map nil)
    ;; `M-x' in a prompt that was opened with `M-x'.
    (let ((enable-recursive-minibuffers t))
      (should (equal (query-replace-live-tests--run
                      (concat "M-x replace-string RET foo RET x"
                              " M-x exit-minibuffer RET")
                      "foo")
                     "x")))))

(ert-deftest query-replace-live-tests-pcre ()
  (skip-unless (pcre-available-p))
  (query-replace-live-tests--with ""
    (should (equal (query-replace-live-tests--run
                    "C-c s M-s p (\\d)+ <f9> RET {\\1} RET" "a12 (3)")
                   "a{2} ({3})"))
    (should (equal (query-replace-live-tests--prompt)
                   "Replace regexp (PCRE): "))
    (should (equal (query-replace-live-tests--run
                    "C-c r M-s p M-s p \\(3\\) RET x RET" "a12 (3)")
                   "a12 (x)"))
    (let ((read-regexp-inhibit-pcre t))
      (should (query-replace-live-tests--error
               "C-c r" #'query-replace-live-toggle-pcre)))
    (let ((search-pcre t))
      (should (equal (query-replace-live-tests--run "C-c r (a) RET x RET" "(a)")
                     "(x)")))))

(ert-deftest query-replace-live-tests-pcre-newline ()
  "In a replacement for a PCRE regexp, \\n and \\t are characters."
  (skip-unless (pcre-available-p))
  (query-replace-live-tests--with ""
    (dolist (query-replace-live '(t nil))
      (let ((search-pcre t))
        (should (equal (query-replace-live-tests--run
                        "C-c r ,(\\s) RET \\ n\\ t[\\ 1] RET" "a, b")
                       "a\n\t[ ]b"))
        ;; The history has what the user typed.
        (should (equal (query-replace-live-tests--run "C-c r RET" "c, d")
                       "c\n\t[ ]d"))
        (should (equal (query-replace-live-tests--run
                        "C-c r , RET \\ \\ n RET" "a,b")
                       "a\\nb"))
        ;; What is in a Lisp expression belongs to Lisp.
        (should (equal (query-replace-live-tests--run
                        "C-c r , RET \\ n\\ ,(string SPC ?\\ n)\\ t RET"
                        "a,b")
                       "a\n\n\tb")))
      (should-error (query-replace-live-tests--run
                     "C-c r , RET \\ n RET" "a,b")))
    (let ((search-pcre t))
      (should (equal (query-replace-live-tests--run
                      "C-M-% , RET ; RET E \\ n RET" "a,b")
                     "a;\nb"))
      (should (equal (query-replace-live-tests--run
                      "C-c r , RET ;\\ ? RET \\ n RET" "a,b")
                     "a;\nb"))
      (should (equal (query-replace-live-tests--run
                      "M-x map-query-replace-regexp RET , RET ;\\ n SPC - RET y y"
                      "a,b,c")
                     "a;\nb-c")))))

(ert-deftest query-replace-live-tests-position ()
  "The prompt for each match says which one it is."
  (query-replace-live-tests--with ""
    (cl-flet ((ask (text answers from to &optional regexp)
                (query-replace-live-tests--set text)
                (let ((prompts nil))
                  (cl-letf (((symbol-function 'read-key)
                             (lambda (prompt &rest _)
                               (push (and (string-match "\\`[0-9]+/[0-9]+"
                                                        prompt)
                                          (substring-no-properties
                                           (match-string 0 prompt)))
                                     prompts)
                               (pop answers))))
                    (perform-replace from to t regexp nil))
                  (nreverse prompts))))
      (should (equal (ask "foo |foo foo foo" '(?y ?n ?y) "foo" "bar")
                     '("1/3" "2/3" "3/3")))
      ;; Going back, and staying at a match.
      (should (equal (ask "|foo foo foo" '(?n ?y ?^ ?^ ?n ?y) "foo" "bar")
                     '("1/3" "2/3" "3/3" "2/3" "1/2" "2/2")))
      (should (equal (ask "|x x x" '(?y ?y ?^ ?^ ?y ?y ?y) "x" "x_1")
                     '("1/3" "2/3" "3/3" "2/3" "1/3" "2/3" "3/3")))
      (should (equal (ask "|foo foo foo" '(?, ?\s ?y ?u ?y ?y) "foo" "bar")
                     '("1/3" "1/3" "2/3" "3/3" "2/3" "3/3")))
      (should (equal (ask "|foo foo" '(?, ?^ ?n ?^ ?y ?y) "foo" "bar")
                     '("1/2" "1/2" "1/2" "2/2" "1/2" "2/2")))
      (cl-letf (((symbol-function 'read-string) (lambda (&rest _) "x")))
        (should (equal (ask "|foo foo foo" '(?, ?E ?, ?y ?E) "foo" "bar")
                       '("1/3" "1/3" "2/3" "2/3" "3/3"))))
      ;; Editing the text.
      (cl-letf (((symbol-function 'recursive-edit)
                 (lambda ()
                   (goto-char (point-min))
                   (insert "bar")
                   (goto-char (point-max))
                   (insert " foo foo"))))
        (should (equal (ask "|foo foo" '(?\C-r ?n ?y ?y ?y) "foo" "bar")
                       '("1/2" "1/4" "2/4" "3/4" "4/4"))))
      ;; A search that fails further below.
      (cl-letf (((symbol-function 'query-replace-live--map-matches)
                 (lambda (&rest _) (error "Stack overflow"))))
        (should (equal (ask "|foo foo" '(?y ?y) "foo" "bar") '(nil nil))))
      ;; The replacement contains a match.
      (should (equal (ask "|foo foo" '(?y ?y) "foo" "foo foo")
                     '("1/2" "2/2")))
      ;; Matches of an empty string.
      (should (equal (ask "|aabcaa" '(?y ?y ?y ?y) "a*" "x" t)
                     '("1/3" "2/3" "3/3")))
      (let ((query-replace-live nil))
        (should (equal (ask "|foo" '(?y) "foo" "bar") '(nil))))
      ;; A search function that finds each match only once.
      (let* ((ends '(4 12))
             (replace-re-search-function
              (lambda (&rest _)
                (when ends
                  (goto-char (1- (pop ends)))
                  (looking-at ".")
                  (goto-char (match-end 0))))))
        (should (equal (ask "|foo foo foo" '(?y ?y) "o" "x" t) '(nil nil)))
        (should (equal (buffer-string) "fox foo fox"))))))

(ert-deftest query-replace-live-tests-region ()
  (query-replace-live-tests--with ""
    (should (equal (query-replace-live-tests--run
                    "C-SPC M-f M-f C-c s foo <f9> RET x RET" "foo bar foo foo")
                   "x bar foo foo"))
    (setq query-replace-defaults nil)
    (should (equal (car query-replace-live-tests--seen)
                   '("Replace string in region: " "foo" ((1 4 nil)))))
    (should (equal (query-replace-live-tests--run
                    "C-SPC M-f M-f C-c s M-s SPC foo <f9> RET x RET"
                    "foo bar foo foo")
                   "x bar x x"))
    (should (equal (query-replace-live-tests--prompt)
                   "Replace string in buffer: "))
    ;; A rectangle has several parts.
    (should (equal (query-replace-live-tests--run
                    "C-x SPC C-f C-f C-n C-c s a <f9> RET x RET"
                    "aaaa\naaaa\n")
                   "xxaa\nxxaa\n"))
    (should (equal (nth 2 (car query-replace-live-tests--seen))
                   '((1 2 nil) (2 3 nil) (6 7 nil) (7 8 nil))))))

(ert-deftest query-replace-live-tests-whole-buffer ()
  (query-replace-live-tests--with ""
    (let ((query-replace-whole-buffer t)
          (isearch-lazy-highlight nil)
          (search-ring nil))
      (pcase-dolist (`(,text ,keys ,prompt ,result)
                     '(("foo |foo" "M-% foo <f9> RET x RET !"
                        "Query replace in buffer: " "x x")
                       ("foo |foo" "C-M-% fo+ <f9> RET x RET !"
                        "Query replace regexp in buffer: " "x x")
                       ("foo |foo" "C-c s foo <f9> RET x RET"
                        "Replace string in buffer: " "x x")
                       ("foo foo| foo" "C-u - M-% foo <f9> RET x RET y q"
                        "Query replace backward in buffer: " "foo foo x")
                       ("foo a |foo" "C-s foo M-% <f9> x RET !"
                        "Query replace in buffer: " "x a x")
                       ;; Only this time from point.
                       ("foo |foo" "M-% M-s SPC foo <f9> RET x RET !"
                        "Query replace: " "foo x")
                       ("foo bar |foo foo" "C-SPC M-f M-% foo <f9> RET x RET !"
                        "Query replace in region: " "foo bar x foo")))
        (deactivate-mark)
        (should (equal (query-replace-live-tests--run keys text) result))
        (should (equal (query-replace-live-tests--prompt) prompt))
        (setq query-replace-defaults nil))
      ;; Afterwards, the mark is where point was.
      (query-replace-live-tests--run "M-% foo RET x RET !" "foo a| foo")
      (should (= (mark t) 4))
      (query-replace-live-tests--run "M-% foo RET x RET y q C-u C-SPC"
                                     "foo a| foo")
      (should (= (point) 4)))))

(ert-deftest query-replace-live-tests-preview ()
  (query-replace-live-tests--with ""
    (pcase-dolist (`(,text ,keys ,matches)
                   '(("foo Foo" "C-c s foo <f9>" ((1 4 nil) (5 8 nil)))
                     ("foo Foo" "C-c s foo RET bar <f9>"
                      ((1 4 "bar") (5 8 "Bar")))
                     ("foo |foo" "C-c s foo RET x <f9>" ((5 8 "x")))
                     ("foo |foo" "M-- C-c s foo RET x <f9>" ((1 4 "x")))
                     ("ab" "C-c r x* RET - <f9>"
                      ((1 1 "-") (2 2 "-")))
                     ("xxa" "C-c r x* RET - <f9>" ((1 3 "-")))
                     ("ab" "C-c r \\(.\\) RET \\1\\1 <f9>"
                      ((1 2 "aa") (2 3 "bb")))
                     ("ab" "C-c r . RET \\# <f9>" ((1 2 "0") (2 3 "1")))
                     ("ab" "C-c r . RET \\,(upcase SPC \\&) <f9>"
                      ((1 2 "A") (2 3 "B")))
                     ;; Nothing to preview yet.
                     ("ab" "C-c r . RET \\ <f9>" ((1 2 nil) (2 3 nil)))
                     ("ab" "C-c r . RET \\,(upcase <f9>"
                      ((1 2 nil) (2 3 nil)))
                     ("ab" "C-c r \\( <f9>" nil)
                     ("ab" "C-c s <f9>" nil)))
      (query-replace-live-tests--run (concat keys " C-g") text)
      (should (equal (nth 2 (car query-replace-live-tests--seen)) matches))
      (should-not (overlays-in (point-min) (point-max))))
    ;; Skip what the replacement skips.
    (let ((query-replace-skip-read-only t))
      (query-replace-live-tests--set "foo foo")
      (put-text-property 1 3 'read-only t)
      (execute-kbd-macro (kbd "C-c s foo <f9> C-g"))
      (should (equal (nth 2 (car query-replace-live-tests--seen))
                     '((5 8 nil))))
      (let ((inhibit-read-only t))
        (erase-buffer)))))

(ert-deftest query-replace-live-tests-folded ()
  "Looking at the matches does not open folds."
  (query-replace-live-tests--with "* foo\nfoo\nfoo\n* foo\n"
    (outline-mode)
    (outline-hide-body)
    (cl-flet ((folded () (let ((search-invisible nil))
                           (isearch-range-invisible 7 14))))
      (should (folded))
      (query-replace-live-tests--run "C-c s foo RET x <f9> C-g")
      (should (folded))
      ;; Only the matches in the headings are shown.
      (should (equal (mapcar #'car (nth 2 (car query-replace-live-tests--seen)))
                     '(3 17)))
      (let ((query-replace-live nil))
        (query-replace-live-tests--run "C-c s foo RET x C-g"))
      (should (folded))
      ;; Selecting a match shows it.
      (let ((open nil))
        (keymap-global-set "<f8>" (lambda ()
                                    (interactive)
                                    (with-selected-window
                                        (minibuffer-selected-window)
                                      (setq open (not (folded))))))
        (query-replace-live-tests--run "C-c s foo C-s C-s <f8> C-g")
        (should open)
        (should (folded))))))

(ert-deftest query-replace-live-tests-hidden ()
  "Of the matches in invisible text, only the first one is shown."
  (query-replace-live-tests--with "x\n* foo\nbar\nbar\n* bar\n"
    (put-text-property 8 16 'invisible t)
    ;; The line ends before the invisible text, where a string is visible.
    (query-replace-live-tests--run "C-c r $ <f9> C-g")
    (should (equal (mapcar #'car (nth 2 (car query-replace-live-tests--seen)))
                   '(2 8 16 22)))
    ;; The first one says that there are matches in the window.
    (let ((search-invisible t))
      (query-replace-live-tests--run "C-c s bar <f9> C-g"))
    (should (equal (mapcar #'car (nth 2 (car query-replace-live-tests--seen)))
                   '(9 19)))))

(defvar query-replace-live-tests--evaluated nil)

(ert-deftest query-replace-live-tests-unsafe ()
  "The preview does not evaluate a form with side effects."
  (query-replace-live-tests--with ""
    (setq query-replace-live-tests--evaluated nil)
    (query-replace-live-tests--run
     (concat "C-c r . RET \\,(setq SPC query-replace-live-tests--evaluated"
             " SPC \\&) <f9> C-g")
     "ab")
    (should (equal (nth 2 (car query-replace-live-tests--seen))
                   '((1 2 nil) (2 3 nil))))
    (should-not query-replace-live-tests--evaluated)))

(ert-deftest query-replace-live-tests-invalid-regexp ()
  (query-replace-live-tests--with "a[b"
    (let ((message nil))
      (keymap-global-set
       "<f8>" (lambda ()
                (interactive)
                (query-replace-live--update)
                (setq message (overlay-get query-replace-live--error-overlay
                                           'after-string))))
      (execute-kbd-macro (kbd "C-c r [ <f8> C-g"))
      (should (string-search "Unmatched [" message))
      (execute-kbd-macro (kbd "C-c r [ M-s r <f8> C-g"))
      (should-not message))
    ;; It is not accepted.
    (should (query-replace-live-tests--error
             "C-c r [" #'query-replace-live-exit))))

(ert-deftest query-replace-live-tests-default ()
  (query-replace-live-tests--with ""
    ;; An empty input repeats the last replacement and how it was done.
    (query-replace-live-tests--run "C-c s M-s c foo RET x RET" "foo Foo")
    (should (equal (query-replace-live-tests--run "C-c s <f9> RET" "foo Foo")
                   "x Foo"))
    (should (equal (query-replace-live-tests--prompt)
                   (concat "Replace string (default case-sensitive string"
                           " foo -> x): ")))
    (query-replace-live-tests--run "C-c r [ab] RET x RET" "ab")
    (should (equal (query-replace-live-tests--run "C-c s RET" "ab[ab]")
                   "xx[xx]"))
    ;; A default from the caller is only for the text to replace.
    (let ((query-replace-read-from-default (lambda () "foo")))
      (should (equal (query-replace-live-tests--run
                      "C-c s <f9> RET y RET" "foo Foo")
                     "y Y"))
      (should (equal (query-replace-live-tests--prompt)
                     "Replace string (default foo): ")))
    ;; TAB also takes the text to replace from the default.
    (query-replace-live-tests--run "C-c s foo RET x RET" "foo")
    (should (equal (query-replace-live-tests--run "C-c s TAB y RET" "foo Foo")
                   "y Y"))
    ;; But it is an error to replace nothing.
    (should (query-replace-live-tests--error
             "C-c s TAB x TAB C-a C-k" #'query-replace-live-exit))
    ;; The switches of this prompt are for the default, too, and the others
    ;; of the default are shown.
    (should (equal (query-replace-live-tests--run "C-c s M-s c RET" "foo Foo")
                   "y Foo"))
    (query-replace-live-tests--run "C-c r y RET x RET" "y")
    (query-replace-live-tests--run "C-c s <f9> C-g")
    (should (equal (query-replace-live-tests--prompt)
                   "Replace string (default regexp y -> x): "))
    ;; They are not for another text in its place.
    (dolist (keys '("TAB z TAB C-a C-k a.b RET"
                    "TAB TAB C-a C-k C-d a.b RET z RET"))
      (query-replace-live-tests--run "C-c r [ab] RET x RET" "ab")
      (should (equal (query-replace-live-tests--run (concat "C-c s " keys)
                                                    "a.b aab")
                     "z aab")))
    ;; Its regexp syntax stays.
    (let ((search-pcre nil))
      (query-replace-live-tests--run "C-c r \\ (a \\ ) RET x RET" "a"))
    (should (equal (query-replace-live-tests--run "C-c s M-s r RET" "a (a)")
                   "x (x)"))
    ;; Control characters are readable.
    (query-replace-live-tests--run "C-c s a C-q C-j b RET x RET" "a\nb")
    (query-replace-live-tests--run "C-c s <f9> C-g")
    (should (equal (query-replace-live-tests--prompt)
                   "Replace string (default a^Jb -> x): "))))

(ert-deftest query-replace-live-tests-history ()
  (query-replace-live-tests--with ""
    (query-replace-live-tests--run "C-c r [ab] RET x RET" "ab")
    (query-replace-live-tests--run "C-c s foo RET y RET" "foo")
    ;; An element brings the settings that it was used with.
    (query-replace-live-tests--run
     "C-c s z <f9> M-p <f9> M-p <f9> M-n <f9> M-n <f9> C-g" "foo")
    (should (equal (mapcar #'butlast (reverse query-replace-live-tests--seen))
                   '(("Replace string (default foo -> y): " "z")
                     ("Replace string (default foo -> y): " "foo y")
                     ("Replace regexp (default string foo -> y): " "[ab] x")
                     ("Replace string (default foo -> y): " "foo y")
                     ("Replace string (default foo -> y): " "z"))))
    (should (equal (query-replace-live-tests--run "C-c s M-p M-p RET" "ab")
                   "xx"))
    ;; In a new replacement, the history is that of replacements, which
    ;; starts with the text to replace.
    (query-replace-live-tests--run
     "C-c s q RET w <f9> M-p <f9> M-p <f9> M-n M-n <f9> M-n <f9> C-g" "foo")
    (should (equal (mapcar #'cadr (reverse (take 5 query-replace-live-tests--seen)))
                   '("q w" "q q" "q x" "q w" "q q")))
    ;; An element without a text to replace.
    (query-replace-live-tests--run "C-c r RET - RET" "")
    (should (equal (query-replace-live-tests--run "C-c s M-p M-p RET" "foo")
                   "y"))))

(ert-deftest query-replace-live-tests-isearch-suggestion ()
  "The last string of Isearch comes with its word mode."
  (query-replace-live-tests--with ""
    (let ((search-ring nil) (isearch-lazy-highlight nil))
      (query-replace-live-tests--run "M-s w a SPC b RET" "a-b  a b")
      (goto-char (point-min))
      (should (equal (query-replace-live-tests--run "C-c s M-n M-n RET x RET")
                     "x  x")))))

(defvar savehist-minibuffer-history-variables)

(ert-deftest query-replace-live-tests-quit ()
  "The text to replace is in the history after quitting."
  (query-replace-live-tests--with ""
    (query-replace-live-tests--run "C-c s foo RET x C-g" "foo")
    (should (equal query-replace-history '("foo")))
    (should-not query-replace-defaults)
    (query-replace-live-tests--run "C-c s foo RET x RET")
    (should (equal query-replace-history '("x" "foo")))))

(ert-deftest query-replace-live-tests-savehist ()
  (query-replace-live-tests--with ""
    (let ((savehist-minibuffer-history-variables nil))
      (cl-progv '(savehist-mode) '(t)
        (query-replace-live-tests--run "C-c s foo RET x RET" "foo"))
      (should (equal savehist-minibuffer-history-variables
                     '(query-replace-history))))))

(ert-deftest query-replace-live-tests-command-history ()
  "The command history has the settings that the user has changed."
  (query-replace-live-tests--with ""
    (query-replace-live-tests--run "C-c s foo RET x RET" "foo")
    (should (equal (take 4 (car command-history))
                   '(replace-string "foo" "x" nil)))
    (should-not (memq :regexp (flatten-tree (car command-history))))
    (query-replace-live-tests--run "C-c s M-s r M-s SPC fo+ RET x RET" "foo")
    (query-replace-live-tests--set "foo |foo")
    (eval (car command-history) t)
    (should (equal (buffer-string) "x x"))
    ;; The selected match does not matter for the next time.
    (query-replace-live-tests--run "M-% foo RET x C-s C-s M-s a y q" "foo foo")
    (should (equal (car (last (car command-history)))
                   '(use-region-noncontiguous-p)))))

(ert-deftest query-replace-live-tests-select ()
  (query-replace-live-tests--with ""
    ;; Start asking at the selected match.
    (dolist (case '(("C-c s foo RET x C-s C-s M-s a y q" "foo x foo foo")
                    ("C-c s foo RET x C-s C-s C-s C-r M-s a y n y"
                     "foo x foo x")
                    ("M-% foo RET x C-s C-s C-s M-s a !" "foo foo x x")
                    ("M-% foo RET x M-s a y q" "x foo foo foo")
                    ("M-% foo RET x M-s d M-s SPC C-s C-s M-s a !"
                     "x x foo foo")))
      (should (equal (query-replace-live-tests--run
                      (car case) "foo foo foo foo")
                     (cadr case))))
    (query-replace-live-tests--set "foo")
    (should (query-replace-live-tests--error
             "M-% foo C-s" #'query-replace-live-next-match))
    ;; Only matches that will be replaced can be selected.
    (query-replace-live-tests--set "foo |foo")
    (should (query-replace-live-tests--error
             "M-% foo C-s" #'query-replace-live-previous-match))
    (query-replace-live-tests--set "foo foo foo")
    (should (query-replace-live-tests--error
             "C-SPC M-f M-f M-% foo C-s C-s" #'query-replace-live-next-match))
    ;; The selection does not survive a change of the text to replace.
    (should (equal (query-replace-live-tests--run
                    "M-% foo C-s C-s o RET x M-s a y q" "fooo foo fooo")
                   "x foo fooo"))
    ;; The rest of the region still limits the replacement.
    (should (equal (query-replace-live-tests--run
                    "C-SPC C-u 3 M-f C-c s foo RET x C-s C-s M-s a !"
                    "foo foo foo foo")
                   "foo x x foo"))
    (should (equal (query-replace-live-tests--run
                    (concat "C-SPC M-f M-f C-c s M-s SPC foo RET x"
                            " C-s M-s a !")
                    "foo foo foo foo")
                   "foo foo x x"))
    ;; Point is where it was after quitting.
    (query-replace-live-tests--run "M-% foo C-s C-s C-g" "|x foo foo")
    (should (= (point) 1))))

(defun query-replace-live-tests--cursors (keys text)
  "Run KEYS in a buffer with TEXT and return where the cursors are.
The value is a list of (POINT . MARK), with the main cursor first and a
MARK of nil if the region is not active."
  (deactivate-mark)
  (query-replace-live-tests--run keys text)
  (let ((cursors nil))
    (multi-cursor-call
     (lambda (_) (push (cons (point) (and mark-active (mark))) cursors)))
    (setq cursors (nreverse cursors))
    (cons (car cursors) (sort (cdr cursors)))))

(ert-deftest query-replace-live-tests-mark-all ()
  "Put cursors at the matches instead of replacing them."
  (query-replace-live-tests--with ""
    (pcase-dolist
        (`(,text ,keys . ,cursors)
         '(("foo bar foo" "M-% foo M-% m" (4 . 1) (12 . 9))
           ("foo bar foo" "M-% foo M-s m" (4 . 1) (12 . 9))
           ("foo bar foo" "C-c s foo RET x M-s m" (4 . 1) (12 . 9))
           ("foo |foo foo" "M-% foo M-% m" (8 . 5) (12 . 9))
           ("foo foo |foo" "M-- M-% foo M-% m" (8 . 5) (4 . 1))
           ;; The main cursor is at the match at or after point.
           ("foo |foo foo" "M-% M-% SPC foo M-% m" (8 . 5) (4 . 1) (12 . 9))
           ("foo f|oo foo" "M-% M-% SPC foo M-% m" (8 . 5) (4 . 1) (12 . 9))
           ("foo foo a|" "M-% M-% SPC foo M-% m" (8 . 5) (4 . 1))
           ;; Or at the selected one.
           ("foo foo foo" "M-% foo C-s C-s M-% m" (8 . 5) (4 . 1) (12 . 9))
           ("foofoofoo" "M-% foo C-s C-s M-% m" (7 . 4) (4 . 1) (10 . 7))
           ("foo foo foo" "C-SPC M-f M-f M-% foo M-% m" (8 . 5) (4 . 1))
           ("Foo foo foob" "M-% M-% w M-% c foo M-% m" (8 . 5))
           ("a1 b22" "C-M-% [0-9]+ M-s m" (3 . 2) (7 . 5))
           ;; Empty matches.
           ("a\nb\nc" "C-M-% ^ M-s m" (1) (3) (5))
           ("a b\na b\na b" "C-x SPC C-n C-f M-% a M-% m" (6 . 5) (2 . 1))
           ("a b\na b" "C-f C-x SPC C-n C-f C-f M-% a M-% m" . error)))
      (ert-info ((format "%S %s" text keys))
        (if (eq cursors 'error)
            (should-error (query-replace-live-tests--cursors keys text)
                          :type 'user-error)
          (should (equal (query-replace-live-tests--cursors keys text)
                         cursors)))
        (should (equal (buffer-string) (string-replace "|" "" text)))
        (multi-cursor-mode -1)))
    ;; This does not add a pair to the history, which would be the default.
    (should-not query-replace-defaults)
    (should (member "foo" query-replace-history))
    (should-not (member "x" query-replace-history))
    ;; Edit at all matches, and undo that in one step.
    (delete-selection-mode 1)
    (unwind-protect
        (progn
          (buffer-enable-undo)
          (should (equal (query-replace-live-tests--run
                          "M-% foo M-% m x y" "foo bar foo")
                         "xy bar xy"))
          (query-replace-live-tests--run "C-/")
          (should (equal (buffer-string) "foo bar foo")))
      (delete-selection-mode -1)
      (multi-cursor-mode -1))
    ;; The old cursors go away.
    (should (equal (query-replace-live-tests--cursors
                    "M-% a M-% m M-% M-% SPC b M-% m" "a a b b")
                   '((6 . 5) (8 . 7))))
    (multi-cursor-mode -1)
    ;; The region of the main cursor is as those of the others.
    (query-replace-live-tests--cursors
     "C-x SPC C-n C-f M-% a M-% m" "a b\na b\na b")
    (should-not rectangle-mark-mode)
    (multi-cursor-mode -1)
    (query-replace-live-tests--cursors
     "M-F M-% M-% SPC foo M-% m C-f" "foo bar foo")
    (should mark-active)
    (multi-cursor-mode -1)
    (deactivate-mark)
    ;; Without a match, the region stays as it is.
    (should-error (query-replace-live-tests--run
                   "C-SPC M-f M-% M-% SPC zzz M-% m" "foo bar foo")
                  :type 'user-error)
    (should (equal (list (point) (mark)) '(4 1)))
    (deactivate-mark)
    ;; Go back to where the command started.
    (query-replace-live-tests--run
     "M-% M-% SPC foo M-% m C-g C-g C-u C-SPC C-u C-SPC" "foo bar| foo")
    (should-not multi-cursor-mode)
    (should (= (point) 8))
    ;; It can be repeated.
    (query-replace-live-tests--run "M-% M-% SPC fo+ M-% r M-% m" "foo |fo")
    (multi-cursor-mode -1)
    (query-replace-live-tests--set "fo foo")
    (eval (car command-history) t)
    (should (= (point) 3))
    (should (equal (multi-cursor-positions) '(7)))
    (multi-cursor-mode -1)
    ;; The selected match does not matter for the next time.
    (query-replace-live-tests--run "M-% foo C-s C-s M-% m" "foo foo foo")
    (should (= (point) 8))
    (multi-cursor-mode -1)
    (deactivate-mark)
    (goto-char 1)
    (eval (car command-history) t)
    (should (= (point) 4))
    (multi-cursor-mode -1)
    ;; There is nothing to search for.
    (dolist (keys '("M-%" "M-% RET" "C-M-% ["))
      (should (equal (query-replace-live-tests--error
                      keys #'query-replace-live-mark-all)
                     "Nothing to search for")))))

(ert-deftest query-replace-live-tests-mark-all-folded ()
  "Open folded text for a cursor in it, unless it has to stay invisible."
  (query-replace-live-tests--with ""
    (dolist (open '(t nil))
      (query-replace-live-tests--set "foo foo foo")
      (deactivate-mark)
      (let ((overlay (make-overlay 5 8))
            (search-invisible 'open))
        (overlay-put overlay 'invisible t)
        (when open
          (overlay-put overlay 'isearch-open-invisible #'delete-overlay))
        (execute-kbd-macro (kbd "M-% foo M-% m"))
        (should (equal (multi-cursor-positions) (if open '(8 12) '(12))))
        (should (eq (and (overlay-buffer overlay) t) (not open)))
        (delete-overlay overlay)
        (multi-cursor-mode -1)))))

(ert-deftest query-replace-live-tests-other-exit ()
  "Ask for the replacement if something else ended the prompt."
  (query-replace-live-tests--with "foo bar"
    (keymap-global-set "<f8>" (lambda () (interactive) (exit-minibuffer)))
    (should (equal (query-replace-live-tests--run "M-% foo <f8> x <f8> !")
                   "x bar"))))

(ert-deftest query-replace-live-tests-isearch ()
  (query-replace-live-tests--with ""
    (let ((search-default-mode nil)
          (isearch-lazy-highlight nil)
          (search-ring nil)
          (regexp-search-ring nil))
      (should (equal (query-replace-live-tests--run
                      "C-s foo M-% <f9> x RET !" "a foo Foo")
                     "a x X"))
      (should (equal (take 2 (car query-replace-live-tests--seen))
                     '("Query replace: " "foo ")))
      ;; Isearch says how to search.
      (should (equal (query-replace-live-tests--run
                      "C-s M-c foo M-% x RET !" "a foo Foo")
                     "a x Foo"))
      (should (equal (query-replace-live-tests--run
                      "M-s w foo M-% <f9> x RET !" "a foob foo")
                     "a foob x"))
      (should (equal (query-replace-live-tests--prompt)
                     "Query replace word: "))
      (should (equal (query-replace-live-tests--run
                      "C-M-s [ab] M-% x RET !" "a b")
                     "x x"))
      ;; The prompt can still change it.
      (should (equal (query-replace-live-tests--run
                      "C-s foo M-% M-% SPC x M-% q RET" "foo |a foo")
                     "x a x"))
      (should (equal (query-replace-live-tests--run
                      "C-s foo M-% M-% c x RET !" "a foo Foo")
                     "a x Foo"))
      (should (equal (query-replace-live-tests--cursors
                      "C-s foo M-% M-% m" "a foo Foo")
                     '((6 . 3) (10 . 7))))
      (multi-cursor-mode -1))))

(ert-deftest query-replace-live-tests-other-commands ()
  "Commands that do not know about the switches."
  (query-replace-live-tests--with "foo |foo"
    (let ((args nil))
      (keymap-global-set
       "<f7>" (lambda ()
                (interactive)
                (setq args (query-replace-read-args "Do it" t))))
      (keymap-global-set
       "<f6>" (lambda ()
                (interactive)
                (query-replace-read-args "Do it" t nil t)))
      (query-replace-live-tests--run "<f7> foo <f9> RET x RET")
      (should (equal args '("foo" "x" nil nil)))
      (should (equal (car query-replace-live-tests--seen)
                     '("Do it: " "foo" ((1 4 nil) (5 8 nil)))))
      (query-replace-live-tests--run "C-u <f7> fo+ RET \\ 1 RET")
      (should (equal args '("fo+" "\\1" t nil)))
      (should (query-replace-live-tests--error
               "<f7> foo" #'query-replace-live-toggle-word))
      (keymap-global-set "<f8>" (lambda ()
                                  (interactive)
                                  (should-error
                                   (query-replace-live-query-from-match))))
      (goto-char (point-min))
      (query-replace-live-tests--run "<f7> foo RET x C-s C-s <f8> RET")
      (should (bobp))
      (should (query-replace-live-tests--error
               "<f6> foo" #'query-replace-live-next-match)))))

(ert-deftest query-replace-live-tests-off ()
  (query-replace-live-tests--with ""
    (let ((query-replace-live nil))
      (cl-letf (((symbol-function 'query-replace-live-read-args)
                 (lambda (&rest _) (error "Live"))))
        (should (equal (query-replace-live-tests--run
                        "C-c s foo RET x RET" "foo")
                       "x"))))))

(provide 'query-replace-live-tests)

;;; query-replace-live-tests.el ends here
