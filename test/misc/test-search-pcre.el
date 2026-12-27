;;; test-search-pcre.el --- Tests for PCRE in search commands  -*- lexical-binding: t; -*-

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

;; Tests for `search-pcre' in Isearch, the commands of replace.el,
;; hi-lock, the RE Builder, Dired and Ibuffer.

;;; Code:

(require 'ert)
(require 'ert-x)
(require 'dired)
(require 'hi-lock)
(require 'ibuffer)
(require 're-builder)

(defmacro search-pcre-tests--with (text &rest body)
  "Run BODY in the selected window, in a buffer with TEXT, point at its start."
  (declare (indent 1) (debug t))
  `(progn
     (skip-unless (pcre-available-p))
     (ert-with-test-buffer (:selected t)
       (let ((search-pcre t) (case-fold-search t) (search-upper-case t)
             (search-default-mode nil) (isearch-lazy-count nil)
             (isearch-lazy-highlight nil) (inhibit-message t)
             (search-ring nil) (regexp-search-ring nil)
             (regexp-history nil) (query-replace-history nil)
             (query-replace-defaults nil) (query-replace-show-preview nil)
             (transient-mark-mode t))
         (insert ,text)
         (goto-char (point-min))
         ,@body))))

(defun search-pcre-tests--keys (keys)
  "Execute KEYS, in the syntax of `kbd'."
  (execute-kbd-macro (kbd keys)))

(ert-deftest search-pcre-tests-isearch ()
  (search-pcre-tests--with "foo(1) foo12 bar3 Foo45\n"
    (search-pcre-tests--keys "C-M-s f o o \\ d + RET")
    (should (equal (match-string 0) "foo12"))
    (should (= (point) 13))
    (should (equal (car regexp-search-ring) "foo\\d+"))
    (should (pcre-regexp-p (car regexp-search-ring)))
    ;; Quantifiers and alternatives go back for an earlier match.
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-s b a r | f o o RET")
    (should (= (point) 4))
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-s o \\ d { 2 } RET")
    (should (= (point) 13))
    ;; Backward.
    (goto-char (point-max))
    (search-pcre-tests--keys "C-M-r ( b a r | o o ) \\ d RET")
    (should (= (point) 20))
    ;; An upper case letter in the name of a group does not count.
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-s ( ? < X > O 4 ) RET")
    (should-not isearch-success)
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-s ( ? < X > f ) ( ? : u | o o ) 4 RET")
    (should (= (point) 23))))

(ert-deftest search-pcre-tests-isearch-toggle ()
  (search-pcre-tests--with "a(b) ab {b}\n"
    ;; The same input in Emacs syntax and in PCRE syntax.
    (search-pcre-tests--keys "C-M-s M-s p ( b ) RET")
    (should (= (point) 5))
    (should-not (pcre-regexp-p (car regexp-search-ring)))
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-s ( b ) RET")
    (should (= (point) 4))
    (should (pcre-regexp-p (car regexp-search-ring)))
    ;; From a literal search, the key turns on PCRE.
    (goto-char (point-min))
    (search-pcre-tests--keys "C-s ( b ) M-s p C-s RET")
    (should isearch-regexp)
    (should (pcre-regexp-p isearch-string))
    ;; DEL does not change the syntax back.
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-s M-s p x DEL ( b ) RET")
    (should (= (point) 5))
    ;; The option selects the initial syntax.
    (goto-char (point-min))
    (let ((search-pcre nil))
      (search-pcre-tests--keys "C-M-s ( b ) RET")
      (should (= (point) 5)))))

(ert-deftest search-pcre-tests-isearch-ring ()
  (search-pcre-tests--with "a(b) ab\n"
    (search-pcre-tests--keys "C-M-s M-s p ( b ) RET")
    ;; An element of the ring keeps its syntax.
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-s C-s RET")
    (should-not (pcre-regexp-p isearch-string))
    (should (= (point) 5))
    ;; One without properties, as from an older session, does not say.
    (setq regexp-search-ring (list "(b)"))
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-s C-s RET")
    (should (pcre-regexp-p isearch-string))
    (should (= (point) 4))))

(ert-deftest search-pcre-tests-isearch-quantifier ()
  "While you type `{N}', its start is literal text."
  (search-pcre-tests--with "aa b\nfoo {a{ x\naaa\n"
    (search-pcre-tests--keys "C-M-s a { 2 } RET")
    (should (= (point) 3))
    (search-pcre-tests--keys "C-M-s { a { RET")
    (should (= (point) 13)))
  (search-pcre-tests--with "xb xa"
    ;; The search does not fail in between, which would end the macro.
    (search-pcre-tests--keys "C-M-s x a { 0 , 1 } RET")
    (should (= (point) 2)))
  (search-pcre-tests--with "a{ a"
    (forward-char)
    ;; Repeating the search wraps around.
    (search-pcre-tests--keys "C-M-s a { C-s RET")
    (should isearch-success)
    (should (= (point) 3)))
  ;; If no quantifier follows, the search fails, which ends the macro.
  (search-pcre-tests--with "aa b"
    (cl-letf (((symbol-function 'ding)
               (lambda (&rest _) (user-error "Bell"))))
      (dolist (keys '("C-M-s a {" "C-M-s a { RET x" "C-M-s a { C-a x" "C-M-s a { 2 C-s x"
                      "C-M-s a { 3 M-% y RET ! x" "C-M-s RET a { RET x"))
        (goto-char (point-min))
        (should-error (search-pcre-tests--keys keys))
        (when isearch-mode
          (isearch-done))
        (should (equal (buffer-string) "aa b")))
      (goto-char (point-min))
      (search-pcre-tests--keys "C-M-s a { 1 , 2 } RET x")
      (should (equal (buffer-string) "aax b")))))

(ert-deftest search-pcre-tests-isearch-edit ()
  (search-pcre-tests--with "(a) a1\n"
    (let* (prompts
           (minibuffer-setup-hook
            (list (lambda () (push (minibuffer-prompt) prompts)))))
      (search-pcre-tests--keys "C-M-s a M-e \\ d RET RET")
      (should (= (point) 7))
      (goto-char (point-min))
      (search-pcre-tests--keys "C-M-s RET ( a ) M-s p RET")
      (should (= (point) 4))
      (should (string-prefix-p "PCRE search" (car prompts)))
      (should (string-prefix-p "PCRE I-search" (cadr prompts))))
    (should-not isearch-pcre)
    (search-pcre-tests--keys "C-M-s a M-% x RET q")
    (should-not isearch-pcre)))

(ert-deftest search-pcre-tests-isearch-state ()
  (search-pcre-tests--with "a(b) ab c(b)\n"
    (search-pcre-tests--keys "C-M-s M-s p ( b ) RET")
    (goto-char (point-min))
    ;; Going back to the text before the ring element restores its syntax.
    (let ((search-ring-update t))
      (search-pcre-tests--keys "C-M-s ( a | b ) M-p DEL RET"))
    (should (equal isearch-string "(a|b)"))
    (should (pcre-regexp-p isearch-string))
    ;; An element that is edited in the minibuffer keeps its syntax.
    (setq regexp-search-ring (cdr regexp-search-ring))
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-s x M-e M-p C-a c RET RET")
    (should (equal isearch-string "c(b)"))
    (should-not (pcre-regexp-p isearch-string))
    (should (= (point) 13)))
  ;; Lisp code that searches outside of Isearch mode uses Emacs syntax.
  (should-not isearch-pcre))

(ert-deftest search-pcre-tests-isearch-yank ()
  (search-pcre-tests--with "x {a|b} {a|b}\n"
    (forward-char 2)
    (kill-new "{a|b}")
    (search-pcre-tests--keys "C-M-s C-y C-s RET")
    (should (equal isearch-string "\\{a\\|b\\}"))
    (should (= (point) 14))))

(ert-deftest search-pcre-tests-upper-case ()
  (skip-unless (pcre-available-p))
  (dolist (re '(#"\Sfoo\W\D" #"(?P<Name>foo)(?P=Name)" #"\p{Han}\P{L}"
                #"\Qfoo\E" #"(?<Foo>a)\k<Foo>\g{Foo}" #"\x{AB}\xCD\cA"
                #"(*SKIP)a" #"(?R)(?i-s:a)" #"\N{U+AB}" #"(?(Foo)a|b)"
                "\\W\\(foo"))
    (should (isearch-no-upper-case-p re t)))
  (dolist (re '(#"Foo" #"\QFoo\E" #"a(?=B)" #"\\Foo" #"\(?P<Foo"
                #"(?(Foo)A|b)" #"[A-Z]" #"\p{Lu}" #"\p{^Ll}" #"[[:upper:]]x"
                "\\W\\(Foo"))
    (should-not (isearch-no-upper-case-p re t))))

(ert-deftest search-pcre-tests-history ()
  "Regexps in the history keep their syntax."
  (search-pcre-tests--with "a (a)"
    (search-pcre-tests--keys "C-M-% M-s p \\ ( a \\ ) RET < \\ 1 > RET !")
    (should (equal (buffer-string) "<a> (<a>)"))
    (dolist (keys '("C-M-% RET !" "C-M-% M-p RET !"))
      (erase-buffer)
      (insert "a (a)")
      (goto-char (point-min))
      (search-pcre-tests--keys keys)
      (should (equal (buffer-string) "<a> (<a>)")))
    ;; Text that was typed before looking at the history has the old syntax.
    (erase-buffer)
    (insert "a (a)")
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-% ( a ) M-p M-n RET x RET !")
    (should (equal (buffer-string) "x (x)"))
    ;; So has text that replaces an entry.
    (erase-buffer)
    (insert "a (a)")
    (goto-char (point-min))
    (setq query-replace-history (list "\\(a\\)")
          query-replace-defaults nil)
    (search-pcre-tests--keys "C-M-% M-n M-p M-p C-a C-k ( a ) RET x RET !")
    (should (equal (buffer-string) "x (x)")))
  ;; The replacement in an entry has no syntax.
  (search-pcre-tests--with "foo bar foo"
    (search-pcre-tests--keys "C-M-% foo RET x RET y q")
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-% M-p RET !")
    (should (equal (buffer-string) "x bar x")))
  ;; The same text in both kinds of syntax.
  (search-pcre-tests--with ""
    (cl-letf (((symbol-function 'read-from-minibuffer) (lambda (&rest _) "(a)")))
      (let ((search-pcre nil))
        (read-regexp "R" nil nil t))
      (read-regexp "R" nil nil t)
      (should (equal (mapcar #'pcre-regexp-p regexp-history) '(t nil))))))

(ert-deftest search-pcre-tests-literal-replace ()
  "A string that is not a regexp never has a syntax."
  (search-pcre-tests--with "abcd za.c"
    (search-pcre-tests--keys "C-M-% a . c RET x RET q")
    (goto-char (point-min))
    (search-pcre-tests--keys "C-u M-% RET")
    (should (equal (buffer-string) "abcd za.c"))
    (goto-char (point-min))
    (search-pcre-tests--keys "M-% M-p M-p M-p C-a z RET x RET !")
    (should (equal (buffer-string) "abcd x"))
    (should (equal (mapcar #'pcre-regexp-p query-replace-history)
                   '(nil nil nil t)))))

(ert-deftest search-pcre-tests-inhibit ()
  (search-pcre-tests--with "foo"
    (search-pcre-tests--keys "C-M-% ( a | f ) RET x RET q")
    (let ((read-regexp-inhibit-pcre t))
      (cl-letf (((symbol-function 'read-from-minibuffer) (lambda (&rest _) "")))
        (should (equal (query-replace-read-from "Q" t) ""))))))

(ert-deftest search-pcre-tests-word ()
  (search-pcre-tests--with "foo12 foo34x afoo5 foo6"
    (let ((regexp (word-search-regexp #"foo\d+|zz")))
      (should (re-search-forward regexp nil t))
      (should (equal (match-string 0) "foo12"))
      (should (re-search-forward regexp nil t))
      (should (= (match-beginning 0) 20)))))

(ert-deftest search-pcre-tests-read-regexp ()
  (search-pcre-tests--with "foo.x\n"
    (cl-flet ((read (keys &rest args)
                (let ((value nil)
                      (map (make-sparse-keymap)))
                  (define-key map [f9]
                              (lambda ()
                                (interactive)
                                (setq value (apply #'read-regexp "R" args))))
                  (use-local-map map)
                  (search-pcre-tests--keys (concat "<f9> " keys))
                  value)))
      (should (pcre-regexp-p (read "a \\ d RET" nil nil t)))
      (should-not (pcre-regexp-p (read "a M-s p RET" nil nil t)))
      (should (pcre-regexp-p (read "a M-s p M-s p RET" nil nil t)))
      (should-not (pcre-regexp-p (read "a RET")))
      ;; An unedited default keeps its syntax.
      (should-not (pcre-regexp-p (read "RET" "\\(x\\)" nil t)))
      (should (pcre-regexp-p (read "RET" #"(x)" nil t)))
      ;; Without the argument PCRE there is no PCRE default.
      (should (equal (read "RET" #"(x)") ""))
      ;; There can be no history.
      (should (equal (read "a RET" nil t t) #"a"))
      (let ((search-pcre nil))
        (should-not (pcre-regexp-p (read "a RET" nil nil t)))))))

(ert-deftest search-pcre-tests-replace ()
  (search-pcre-tests--with "a1 (b22) c\n"
    (search-pcre-tests--keys
     "C-M-% ( \\ w ) ( \\ d + ) RET < \\ 2 \\ 1 > RET !")
    (should (equal (buffer-string) "<1a> (<22b>) c\n"))
    (should (pcre-regexp-p (caar query-replace-defaults)))
    ;; The default repeats the last replacement with its syntax.
    (erase-buffer)
    (insert "z9")
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-% RET !")
    (should (equal (buffer-string) "<9z>"))
    ;; Emacs syntax, with parentheses that match themselves.
    (erase-buffer)
    (insert "(b) b")
    (goto-char (point-min))
    (search-pcre-tests--keys "C-M-% M-s p ( b ) RET x RET !")
    (should (equal (buffer-string) "x b"))
    ;; Word-delimited.
    (erase-buffer)
    (insert "ab1 b1 b22")
    (goto-char (point-min))
    (search-pcre-tests--keys "C-u C-M-% b \\ d + RET x RET !")
    (should (equal (buffer-string) "ab1 x x"))))

(ert-deftest search-pcre-tests-replace-from-isearch ()
  (search-pcre-tests--with "a1 b2 c\n"
    (search-pcre-tests--keys "C-M-s \\ w \\ d M-% x RET !")
    (should (equal (buffer-string) "x x c\n"))))

(ert-deftest search-pcre-tests-replace-preview ()
  (search-pcre-tests--with "a1 b2 c\n"
    (let ((query-replace-live nil)
          (query-replace-show-preview 'replacement-only)
          (texts nil))
      (cl-letf* ((format (symbol-function 'replace-preview--format))
                 ((symbol-function 'replace-preview--format)
                  (lambda (&rest args)
                    (push args texts)
                    (apply format args))))
        (search-pcre-tests--keys "C-M-% ( \\ w ) \\ d RET \\ 1 ! RET !"))
      (should (member '("b2" "b!") texts))
      (should (equal (buffer-string) "a! b! c\n")))))

(ert-deftest search-pcre-tests-minibuffer-parens ()
  (skip-unless (pcre-available-p))
  (let ((read-regexp--syntax 'pcre))
    (with-temp-buffer
      (insert #"(a\([)\]\w(]){2}[]x[:alpha:](]\]")
      (minibuffer--regexp-propertize)
      (should (equal (apply #'string
                            (mapcar (lambda (pos)
                                      (if (get-text-property pos 'syntax-table)
                                          ?.
                                        (char-after pos)))
                                    (number-sequence 1 (1- (point-max)))))
                     "(a..[......]){2}[.x[:alpha:].]..")))))

(ert-deftest search-pcre-tests-lines ()
  (search-pcre-tests--with "a1\nb\n(c)\nd44\n"
    (save-window-excursion
      (search-pcre-tests--keys "M-x occur RET \\ d + $ RET")
      (with-current-buffer "*Occur*"
        (should (string-match-p "\\`2 matches" (buffer-string)))
        (kill-buffer)))
    (goto-char (point-min))
    (search-pcre-tests--keys "M-x flush-lines RET ^ ( a | d ) \\ d + RET")
    (should (equal (buffer-string) "b\n(c)\n"))))

(ert-deftest search-pcre-tests-hi-lock ()
  (search-pcre-tests--with "a1\nb(1)\nc22\n"
    (let ((hi-lock-auto-select-face t) (hi-lock-use-overlays t))
      (search-pcre-tests--keys "M-x highlight-regexp RET ( \\ d ) \\ 1 RET")
      (should-not (get-char-property 2 'hi-lock-overlay))
      (should (get-char-property 10 'hi-lock-overlay))
      ;; The same text in Emacs syntax is another regexp.
      (search-pcre-tests--keys "M-x highlight-regexp RET ( 1 ) RET")
      (should (get-char-property 2 'hi-lock-overlay))
      (hi-lock-unface-buffer t)
      (should-not (get-char-property 10 'hi-lock-overlay))
      (search-pcre-tests--keys
       "M-x highlight-regexp RET M-s p ( 1 ) RET")
      (should-not (get-char-property 2 'hi-lock-overlay))
      (should (get-char-property 6 'hi-lock-overlay))
      (search-pcre-tests--keys
       "M-x highlight-lines-matching-regexp RET a | c RET")
      (should (get-char-property 1 'hi-lock-overlay))
      (should (get-char-property 9 'hi-lock-overlay)))))

(ert-deftest search-pcre-tests-dired ()
  (skip-unless (pcre-available-p))
  (ert-with-temp-directory dir
    (dolist (file '("a1.txt" "b.txt" "c22.el"))
      (write-region "" nil (expand-file-name file dir) nil 'silent))
    (let ((search-pcre t) (inhibit-message t) (dired-regexp-history nil)
          (buffer (dired-noselect dir)))
      (unwind-protect
          (save-window-excursion
            (switch-to-buffer buffer)
            (cl-flet ((marked (keys)
                        (dired-unmark-all-marks)
                        (search-pcre-tests--keys keys)
                        (mapcar #'file-name-nondirectory
                                (dired-get-marked-files))))
              (should (equal (marked "% m \\ d { 1 } \\ . ( t | x ) + RET")
                             '("a1.txt")))
              (should (equal (marked "% m M-s p [ 0 - 9 ] \\ { 2 \\ } RET")
                             '("c22.el")))
              (dired-goto-file (expand-file-name "b.txt" dir))
              ;; The second suggestion is a regexp for the extension.
              (should (equal (marked "% m M-n M-n RET")
                             '("a1.txt" "b.txt")))))
        (kill-buffer buffer)))))

(ert-deftest search-pcre-tests-ibuffer ()
  (search-pcre-tests--with "x12\n"
    (rename-buffer "search-pcre-1" t)
    (let ((buffer (current-buffer)))
      (save-window-excursion
        (ibuffer nil "*search-pcre-ibuffer*")
        (unwind-protect
            (progn
              (search-pcre-tests--keys
               "% n ^ s ( e a ) r c h - p c r e - \\ d RET")
              (should (equal (ibuffer-marked-buffer-names)
                             (list (buffer-name buffer)))))
          (kill-buffer "*search-pcre-ibuffer*"))))))

(ert-deftest search-pcre-tests-re-builder ()
  (search-pcre-tests--with "a1 (b)\n"
    (let ((buffer (current-buffer)))
      (dolist (syntax '(string read))
        (with-current-buffer buffer (kill-local-variable 'reb-regexp))
        (let ((reb-re-syntax syntax)
              (reb-blink-delay 0))
          (save-window-excursion
            (re-builder)
            (should (equal (string-trim (buffer-string)) "#\"\""))
            (search-pcre-tests--keys "( \\ d )")
            (with-current-buffer buffer
              (should (equal reb-regexp "(\\d)"))
              (should (pcre-regexp-p reb-regexp)))
            (should (= (reb-count-subexps (reb-target-value 'reb-regexp)) 1))
            ;; Without the `#' it is an Emacs regexp.
            (erase-buffer)
            (insert "\"(b)\"")
            (with-current-buffer buffer
              (should-not (pcre-regexp-p reb-regexp))
              (should (equal reb-regexp "(b)")))
            (goto-char (point-min))
            (insert "#")
            (with-current-buffer buffer
              (should (pcre-regexp-p reb-regexp)))
            (reb-copy)
            (should (equal (current-kill 0) "#\"(b)\""))
            ;; A double quote needs a backslash in the literal.
            (erase-buffer)
            (insert (if (eq syntax 'string) "#\"\"(b)\"" "#\"\\\"(b)\""))
            (reb-copy)
            (should (equal (current-kill 0) "#\"\\\"(b)\""))
            (reb-change-syntax 'read)
            (should (equal (string-trim (buffer-string)) "#\"\\\"(b)\""))
            (reb-kill-buffer)))
        (with-current-buffer buffer (kill-local-variable 'reb-regexp)))
      (let ((reb-re-syntax 'rx))
        (save-window-excursion
          (re-builder)
          (should-not (string-search "#" (buffer-string)))
          (reb-kill-buffer))))))

(provide 'test-search-pcre)

;;; test-search-pcre.el ends here
