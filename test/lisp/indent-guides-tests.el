;;; indent-guides-tests.el --- tests for indent-guides  -*- lexical-binding: t -*-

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
(require 'ert-x)
(require 'treesit)
(require 'indent-guides)

(defvar python-mode-hook)

(defmacro indent-guides-tests--with-text (text &rest body)
  "Run BODY with TEXT in the only window, with guides at every 4 columns.
Point is at the first `^' in TEXT, which is removed, or at the start."
  (declare (indent 1) (debug t))
  `(let ((redisplay-skip-initial-frame nil))
     (save-window-excursion
       (with-temp-buffer
         (delete-other-windows)
         (insert ,text)
         (goto-char (point-min))
         (if (search-forward "^" nil t)
             (delete-char -1)
           (goto-char (point-min)))
         (setq indent-tabs-mode nil
               indent-guides 4)
         (indent-guides-mode 1)
         (set-window-buffer nil (current-buffer))
         (set-window-point nil (point))
         ,@body))))

(defun indent-guides-tests--redisplay ()
  "Lay out the windows; without `force-window-update' nothing may happen."
  (force-window-update)
  (redisplay t))

(defun indent-guides-tests--rows (&optional window)
  "Return the columns of the guides on each screen line of WINDOW.
Value is a list of elements (ROW COLUMN...), without lines that have no
guides."
  (indent-guides-tests--redisplay)
  (mapcar (lambda (row) (cons (car row) (nthcdr 3 row)))
          (indent-guides--displayed window)))

(defun indent-guides-tests--current ()
  "Return a list of elements (ROW . N), where guide N of ROW is the current one."
  (indent-guides-tests--redisplay)
  (delq nil (mapcar (lambda (row)
                      (unless (zerop (nth 2 row)) (cons (car row) (nth 2 row))))
                    (indent-guides--displayed))))

(defun indent-guides-tests--outside ()
  "Return a list of elements (ROW . N), with N guides of ROW outside of the scope."
  (indent-guides-tests--redisplay)
  (mapcar (lambda (row) (cons (car row) (nth 1 row)))
          (indent-guides--displayed)))

(ert-deftest indent-guides-test-columns ()
  (indent-guides-tests--with-text
      "a\n    b\n        c\n      d\n            e\nf\n"
    ;; There is none at the column of the text.
    (should (equal (indent-guides-tests--rows)
                   '((2 4) (3 4) (4 4 8))))
    (setq indent-guides 2)
    (should (equal (indent-guides-tests--rows)
                   '((1 2) (2 2 4 6) (3 2 4) (4 2 4 6 8 10))))
    (dolist (value '(nil 0 -1 foo))
      (setq indent-guides value)
      (should-not (indent-guides-tests--rows)))
    (setq indent-guides 4)
    (should (indent-guides-tests--rows))
    (indent-guides-mode -1)
    (should-not (indent-guides-tests--rows))))

(ert-deftest indent-guides-test-blank-lines ()
  "Blank lines have the guides of the deeper one of their neighbors."
  (indent-guides-tests--with-text
      "a\n        b\n\n    c\n\n            d\n\ne\n\n        f\n\n"
    (should (equal (indent-guides-tests--rows)
                   '((1 4) (2 4) (4 4 8) (5 4 8) (8 4) (9 4))))
    ;; Whitespace on the line itself counts too, up to one more level.
    (goto-char (point-max))
    (insert (make-string 20 ?\s))
    (should (equal (assq 11 (indent-guides-tests--rows)) '(11 4 8)))))

(ert-deftest indent-guides-test-brackets ()
  "Text that is aligned with a bracket is one level deeper."
  (indent-guides-tests--with-text
      (concat "    foo (a,\n"
              "                 b,\n"
              "                 [c,\n"
              "                              d])\n"
              "    foo ()\n"
              "                 e\n"
              "    *foo = bar (f,\n"
              "                g)\n"
              "    # bar (h\n"
              "                i\n")
    (should (equal (indent-guides-tests--rows)
                   '((1 4) (2 4) (3 4 8) (5 4 8 12 16) (7 4)
                     (9 4 8 12))))
    ;; The line above can be less indented than the one with the bracket.
    (erase-buffer)
    (insert "a\n"
            "        foo (b,\n"
            "#ifdef C\n"
            "             d,\n"
            "        \"\"\",\n"
            "             e)\n"
            "    f\n"
            "             g\n")
    (should (equal (indent-guides-tests--rows)
                   '((1 4) (3 4 8) (4 4) (5 4 8) (7 4 8 12))))
    (erase-buffer)
    (set-syntax-table (make-syntax-table))
    (modify-syntax-entry ?/ ". 124b")
    (modify-syntax-entry ?* ". 23")
    (insert "    /* a ( */ foo (b,\n                 c)\n"
            "    /* d ( */ foo\n                 e\n")
    (should (equal (indent-guides-tests--rows) '((1 4) (3 4 8 12 16))))))

(ert-deftest indent-guides-test-blocks ()
  "A brace or bracket at the end of a line starts a block.
The text in it can be indented by more than `indent-guides'."
  (indent-guides-tests--with-text
      (concat "f (a) {\n"
              "    if (a) {\n"
              "        g (b, {  // c\n"
              "            d: [ # e\n"
              "                h (\n"
              "                        i)\n"
              "        {j,\n"
              "            k}\n"
              "    } [\n"
              "        l\n")
    (setq indent-guides 2)
    (should (equal (indent-guides-tests--rows)
                   '((1 2) (2 2 4 6) (3 2 4 6 8 10) (4 2 4 6 8 10 12 14)
                     (5 2 4 6 8 10 12 14 16) (6 2 4 6) (7 2 4 6 8)
                     (8 2) (9 2 4 6))))
    ;; A bracket that is closed by then.  Closing brackets have the guides of
    ;; the line that they belong to.
    (erase-buffer)
    (insert "f (a,\n"
            "   b) {\n"
            "    if (c &&\n"
            "        d) {\n"
            "        e\n"
            "    }\n"
            "    g (h,\n"
            "          i\n"
            "          ) j\n"
            "}\n")
    (should (equal (indent-guides-tests--rows)
                   '((1 2) (2 2) (3 2 4) (4 2 4 6) (5 2) (6 2) (7 2 4)
                     (8 2 4))))
    ;; Far below the closed bracket.
    (search-backward "        e\n")
    (dotimes (_ 700)
      (insert "        x\n"))
    (set-window-start nil (point))
    (should (equal (car (indent-guides-tests--rows)) '(0 2 4 6)))
    ;; Brackets in comments do not close it.
    (erase-buffer)
    (insert "  f (a,\n"
            "         // 1) b\n"
            "         c,\n")
    (should (equal (indent-guides-tests--rows) '((1 2) (2 2))))
    ;; What is nested in the arguments has a guide below their start.
    (erase-buffer)
    (insert "f (\n"
            "    g (\n"
            "        h (\n"
            "            i,\n"
            "            j)))\n")
    (should (equal (indent-guides-tests--rows)
                   '((1 2) (2 2 4) (3 2 4 6 8) (4 2 4 6 8))))
    ;; The text of a comment after a brace is aligned with it.
    (erase-buffer)
    (set-syntax-table (make-syntax-table))
    (modify-syntax-entry ?/ ". 124b")
    (modify-syntax-entry ?* ". 23")
    (insert "  { /* a\n"
            "         b */\n"
            "  { /* c */\n"
            "         d\n")
    (should (equal (indent-guides-tests--rows) '((1 2) (3 2 4 6 8))))))

(ert-deftest indent-guides-test-interruptions ()
  "Less indented lines in brackets do not end the blocks around them."
  (indent-guides-tests--with-text
      (concat "f () {\n"
              "    if x\n"
              "        cat <<EOF\n"
              "y (\n"
              ")\n"
              "EOF\n"
              "        z\n"
              "\n"
              "            foo (a,\n"
              "#ifdef A\n"
              "                 bar (b,\n"
              "#ifdef B\n"
              "                      c))\n"
              "  d\n"
              "        e\n"
              "}\n")
    (should (equal (indent-guides-tests--rows)
                   '((2 4) (6 4) (7 4 8) (8 4 8) (10 4 8 12) (12 4 8 12 16)
                     (14 4))))
    ;; A closing bracket has the guides of the line with the open one.
    (erase-buffer)
    (insert "    foo (a,\n"
            "                 [\n"
            "# b\n"
            "                 ],\n"
            "                 c)\n")
    (should (equal (indent-guides-tests--rows) '((1 4) (3 4) (4 4))))
    ;; Text in brackets that is not indented.
    (erase-buffer)
    (insert "foo (a,\n"
            "           b)\n"
            "namespace c {\n"
            "// (d\n"
            "e = f +\n"
            "           g\n")
    (should (equal (indent-guides-tests--rows) '((1 4) (5 4 8))))))

(ert-deftest indent-guides-test-comments ()
  "The lines of a comment are not deeper than its first line."
  (indent-guides-tests--with-text
      (concat "    a\n"
              "    /* b\n"
              "       c\n"
              "\n"
              "             d */\n"
              "        e\n"
              "        /** f */\n"
              "            g\n"
              "        /*\n"
              "         * h\n"
              "         */\n"
              "        i\n")
    ;; Not in this syntax table.
    (should (equal (assq 4 (indent-guides-tests--rows)) '(4 4 8 12)))
    (set-syntax-table (make-syntax-table))
    (modify-syntax-entry ?/ ". 124b")
    (modify-syntax-entry ?* ". 23")
    (should (equal (indent-guides-tests--rows)
                   '((5 4) (6 4) (7 4 8) (8 4) (9 4) (10 4) (11 4))))
    ;; Text in the column of the start of the comment.
    (erase-buffer)
    (insert "        /*\n        a\n                b */\n                c\n")
    (should (equal (indent-guides-tests--rows)
                   '((0 4) (1 4) (2 4) (3 4 8 12))))
    ;; A comment without an end.
    (erase-buffer)
    (insert "    /* a\n            b")
    (should-not (indent-guides-tests--rows))))

(ert-deftest indent-guides-test-number-sign ()
  "A number sign starts a comment, but in Lisp a part of an expression."
  (indent-guides-tests--with-text
      (concat "(defun f (x)\n"
              "  (mapc\n"
              "   #'(lambda (y)\n"
              "       (when y\n"
              "         (g y)))\n"
              "   x))\n")
    (setq indent-guides 2)
    (dolist (test '(("<" (3 2 4 6) (4 2 4 6 8) (5 2))
                    ("'" (3 2 4) (4 2 4 6) (5 2))
                    ("_ p" (3 2 4) (4 2 4 6) (5 2))))
      (set-syntax-table (make-syntax-table))
      (modify-syntax-entry ?# (car test))
      ;; Neither does it matter what was parsed last, here in the function
      ;; that finds the scope.
      (dolist (other '(nil "<" "_ p"))
        (setq indent-guides-scope-function nil)
        (indent-guides-tests--redisplay)
        (when other
          (setq indent-guides-scope-function
                (lambda (_)
                  (with-temp-buffer
                    (set-syntax-table (make-syntax-table))
                    (modify-syntax-entry ?# other)
                    (insert "# a")
                    (backward-word)
                    nil))))
        (ert-info ((format "Syntax %S, then %S" other (car test)))
          (should (equal (last (indent-guides-tests--rows) 3)
                         (cdr test))))))))

(ert-deftest indent-guides-test-strings ()
  "Brackets in a string do not count."
  (indent-guides-tests--with-text
      (concat "    if a == '(':\n"
              "        b\n"
              "    if c (\"\\\"[\", d):\n"
              "        e\n"
              "    f (\")\",\n"
              "       g)\n"
              "    it's (\n"
              "          h)\n")
    (set-syntax-table (make-syntax-table))
    (modify-syntax-entry ?' "\"")
    (should (equal (indent-guides-tests--rows)
                   '((1 4) (3 4) (5 4) (7 4))))
    (setq-local indent-guides-flat-brackets '(?\( ?\[))
    (insert "    if a == '(':\n"
            "        if b:\n"
            "            c\n")
    (goto-char (point-min))
    (should (equal (take 2 (indent-guides-tests--rows))
                   '((1 4) (2 4 8))))
    ;; The quote is not one in the language.
    (modify-syntax-entry ?' "_")
    (should (equal (take 2 (indent-guides-tests--rows))
                   '((1 4) (2 4))))
    ;; The line above that leaves a bracket open is the same with and
    ;; without the brackets that do not count.
    (kill-local-variable 'indent-guides-flat-brackets)
    (modify-syntax-entry ?? "_")
    (dolist (test '(("\"(\"" . "\")\"") ("?\\(" . "?\\)") ("a" . "b\n# )")
                    ;; Other brackets after a backslash count.
                    ("\\(x)" . "\\(\n\\)")))
      (erase-buffer)
      (insert "    a\n"
              "        b (" (car test) ",\n"
              "                         c)\n"
              "        d (" (cdr test) ",\n"
              "                         e)\n")
      (ert-info ((format "%S" test))
        (should (equal (last (indent-guides-tests--rows))
                       `((,(if (string-search "\n" (cdr test)) 5 4)
                          4 8))))))))

(ert-deftest indent-guides-test-distant-lines ()
  "The guides do not depend on which lines were displayed before."
  (indent-guides-tests--with-text
      (concat "    foo (a,\n"
              (mapconcat (lambda (i) (format "             b%d,\n" i))
                         (number-sequence 1 600))
              "             c)\n")
    (goto-char (point-max))
    (recenter -1)
    (should (equal (delete-dups (mapcar #'cdr (indent-guides-tests--rows)))
                   '((4))))))

(ert-deftest indent-guides-test-strings-on-blank-lines ()
  (indent-guides-tests--with-text "a\n            b\n\n            c\n"
    (goto-char (point-min))
    (forward-line 2)
    (let ((overlay (make-overlay (point) (point))))
      (dolist (spec '(("xyz" 4 8) ("wvxyz" 8) ("x    y" 8) ("     x" 4 8)
                      ("x\ny")))
        (dolist (property '(before-string after-string))
          (overlay-put overlay property (car spec))
          (should (equal (cdr (assq 2 (indent-guides-tests--rows)))
                         (cdr spec)))
          (overlay-put overlay property nil)))
      ;; An empty line of a string.
      (insert "    ")
      (move-overlay overlay (point) (point))
      (overlay-put overlay 'after-string "x\n\n  y")
      (should (equal (assq 3 (indent-guides-tests--rows)) '(3)))
      (delete-overlay overlay)
      (delete-region (pos-bol) (point)))
    ;; The current guide is not that of the line above.
    (let ((overlay (make-overlay (point) (point)))
          scope-pos)
      (overlay-put overlay 'after-string "x\ny")
      (setq-local indent-guides-scope-function
                  (lambda (pos) (setq scope-pos pos) nil))
      (indent-guides-tests--rows)
      (should (equal scope-pos (point)))
      (delete-overlay overlay))
    (setq buffer-display-table (make-display-table))
    (aset buffer-display-table ?\n (vector ?$ ?\n))
    (should (equal (indent-guides-tests--rows) '((1 4 8) (2 4 8) (3 4 8))))))

(ert-deftest indent-guides-test-tabs ()
  (indent-guides-tests--with-text "a\n\tb\n  \t  c\n\t\n\t\td\n"
    (setq tab-width 8)
    (should (equal (indent-guides-tests--rows)
                   '((1 4) (2 4 8) (3 4 8 12) (4 4 8 12))))
    (set-window-hscroll nil 3)
    (should (equal (mapcar #'car (indent-guides-tests--rows)) '(1 2 3 4)))
    (should (equal (cdr (assq 4 (indent-guides-tests--rows))) '(1 5 9)))))

(ert-deftest indent-guides-test-horizontal-scrolling ()
  (indent-guides-tests--with-text
      "a\n            b\n\n            c\n"
    (setq truncate-lines t)
    (dolist (hscroll '(1 4 5 9))
      (set-window-hscroll nil hscroll)
      (let ((columns (cl-loop for column in '(4 8)
                              when (>= column hscroll)
                              collect (- column hscroll)))
            (rows (indent-guides-tests--rows)))
        ;; Column 0 can show the sign for truncation instead.
        (dolist (row '(1 2 3))
          (should (equal (remq 0 (cdr (assq row rows)))
                         (remq 0 columns))))))))

(ert-deftest indent-guides-test-prefixes ()
  "Line prefixes move the guides."
  (indent-guides-tests--with-text "a\n        b\n\n        c\n"
    (put-text-property 3 6 'line-prefix "::")
    (should (equal (indent-guides-tests--rows) '((1 6) (2 4) (3 4))))
    (remove-text-properties (point-min) (point-max) '(line-prefix nil))
    (setq line-prefix "::")
    (should (equal (indent-guides-tests--rows) '((1 6) (2 6) (3 6))))))

(ert-deftest indent-guides-test-invisible-text ()
  (indent-guides-tests--with-text
      "a\n        b\n            c\n\n        d\n    e\n"
    (search-forward "b")
    (let ((overlay (make-overlay (point) (progn (search-forward "d")
                                                (line-end-position 0)))))
      (goto-char (point-min))
      (overlay-put overlay 'invisible t)
      (should (equal (indent-guides-tests--rows) '((1 4) (2 4))))
      (delete-overlay overlay)
      (should (equal (indent-guides-tests--rows)
                     '((1 4) (2 4 8) (3 4 8) (4 4)))))
    ;; A blank line has nothing from hidden lines.
    (erase-buffer)
    (insert "a\n        b\n            c\n                d\n\n        e\n")
    (let ((beg (progn (search-backward "b") (1+ (point)))))
      (should (equal (assq 4 (indent-guides-tests--rows)) '(4 4 8 12)))
      (overlay-put (make-overlay beg (progn (search-forward "d") (point)))
                   'invisible t)
      (should (equal (indent-guides-tests--rows) '((1 4) (2 4) (3 4)))))))

(ert-deftest indent-guides-test-continuation-lines ()
  "Continuation lines have guides if they have a prefix of blanks."
  (indent-guides-tests--with-text
      (concat "a\n            " (make-string 200 ?x) "\n            b\n")
    (setq truncate-lines nil)
    (let ((rows (indent-guides-tests--rows)))
      (should (equal (mapcar #'cdr rows) '((4 8) (4 8)))))
    (dolist (spec '((12 4 8) (7 4) ("            " 4 8) ("     >  " 4)
                    (">           ")))
      (setq wrap-prefix (if (integerp (car spec))
                            `(space :width ,(car spec))
                          (car spec)))
      (should (equal (cdr (assq 2 (indent-guides-tests--rows)))
                     (cdr spec))))
    ;; The guides do not know about the width of the line prefix there.
    (setq wrap-prefix "              " line-prefix "::")
    (should (equal (mapcar #'cdr (indent-guides-tests--rows))
                   '((6 10) (6 10))))))

(ert-deftest indent-guides-test-current ()
  (indent-guides-tests--with-text
      "a\n    b\n        c^\n    d\ne\n    f\n        g\n"
    (let ((indent-guides-highlight 'depth))
      (should (equal (indent-guides-tests--current) '((2 . 1) (6 . 1))))
      (setq indent-guides-highlight 'block)
      (should (equal (indent-guides-tests--current) '((2 . 1))))
      (setq indent-guides-highlight nil)
      (should-not (indent-guides-tests--current))
      ;; On the line that starts a block, it is that of the block.
      (setq indent-guides-highlight 'block)
      (search-backward "b")
      (should (equal (indent-guides-tests--current) '((2 . 1))))
      (search-forward "d")
      (should (equal (indent-guides-tests--current) '((2 . 1))))
      (goto-char (point-min))
      (should-not (indent-guides-tests--current)))))

(ert-deftest indent-guides-test-current-moves ()
  "The current guide follows point, and only rows with it change."
  (indent-guides-tests--with-text
      "a\n    b\n        c\n            d\n        e\n"
    (let ((indent-guides-highlight 'depth))
      (dolist (step '(("c" (2 . 1) (3 . 1) (4 . 1))
                      ("d" (3 . 2))
                      ("e" (3 . 2))
                      ("a")
                      ("d" (3 . 2))))
        (goto-char (point-min))
        (search-forward (car step))
        (should (equal (indent-guides-tests--current)
                       (if (equal (car step) "c")
                           ;; The line opens the block of "d".
                           '((3 . 2))
                         (cdr step))))))))

(ert-deftest indent-guides-test-scope ()
  "Guides around the scope and beside it are outside of it."
  (indent-guides-tests--with-text
      "a\n        b\n            c^\n            d\n        e\n"
    (should (equal (indent-guides-tests--outside)
                   '((1 . 0) (2 . 0) (3 . 0) (4 . 0))))
    (let* ((calls 0)
           (beg (save-excursion (search-backward "b") (point)))
           (end (save-excursion (search-forward "d") (point))))
      (setq indent-guides-scope-function
            (lambda (pos)
              (setq calls (1+ calls))
              (should (= pos (save-excursion (back-to-indentation) (point))))
              (cons beg end)))
      (should (equal (indent-guides-tests--outside)
                     '((1 . 1) (2 . 1) (3 . 1) (4 . 1))))
      ;; It is called once for a line.
      (forward-char -1)
      (redisplay t)
      (should (= calls 1))
      (forward-line 1)
      (redisplay t)
      (should (= calls 2)))
    ;; The scope can start on a line that is aligned with a bracket.
    (erase-buffer)
    (insert "    a (b,\n                 c {\n                     d\n")
    (setq indent-guides-scope-function (lambda (_) (cons 11 (point-max))))
    (forward-line -1)
    (should (equal (indent-guides-tests--outside)
                   '((1 . 1) (2 . 1))))
    (should (equal (indent-guides-tests--rows) '((1 4) (2 4 8))))
    (erase-buffer)
    (insert "a\n        b\n            c\n            d\n        e\n")
    (forward-line -1)
    ;; Another function takes effect immediately.
    (setq indent-guides-scope-function #'ignore)
    (redisplay t)
    (should (equal (mapcar (lambda (row) (nth 1 row))
                           (indent-guides--displayed))
                   '(0 0 0 0)))
    ;; Anything else than a scope is no scope, and an error is harmless.
    (end-of-line)
    (dolist (value (list nil t '(1) '(a . b) '(-10 . 100000)))
      (setq indent-guides-scope-function (lambda (_) value))
      (insert "x")
      (should (equal (mapcar #'cdr (indent-guides-tests--outside))
                     '(0 0 0 0))))
    (setq indent-guides-scope-function (lambda (_) (error "Error")))
    (insert "x")
    (let ((inhibit-message t))
      (should (= (length (indent-guides-tests--rows)) 4)))))

(ert-deftest indent-guides-test-narrowing ()
  (indent-guides-tests--with-text "a\n    b\n        c\n        d\n"
    (setq indent-guides-scope-function
          (lambda (_) (cons (point-min) (point-max))))
    (search-forward "c")
    (should (equal (indent-guides-tests--rows) '((2 4) (3 4))))
    (narrow-to-region (line-beginning-position) (point-max))
    (should (equal (indent-guides-tests--rows) '((0 4) (1 4))))
    (should (equal (indent-guides-tests--outside) '((0 . 1) (1 . 1))))
    ;; No scope is not the same as the accessible portion.
    (setq indent-guides-scope-function #'ignore)
    (should (equal (indent-guides-tests--outside) '((0 . 0) (1 . 0))))
    (narrow-to-region (point) (point))
    (should-not (indent-guides-tests--rows))))

(ert-deftest indent-guides-test-two-windows ()
  "Each window shows the guide of its own point."
  (indent-guides-tests--with-text "a\n    b\n        c\n            d\n"
    (let ((other (split-window-below)))
      (search-forward "d")
      (set-window-point other (point-min))
      (redisplay t)
      (should (equal (mapcar (lambda (row) (nth 2 row))
                             (indent-guides--displayed))
                     '(0 2)))
      (should (equal (mapcar (lambda (row) (nth 2 row))
                             (indent-guides--displayed other))
                     '(0 0))))))

(ert-deftest indent-guides-test-scope-only ()
  (indent-guides-tests--with-text
      "a\n        b\n            c^\n\n            d\n        e\n"
    (let ((indent-guides-scope-only t)
          (scope (cons (save-excursion (search-backward "b") (point))
                       (save-excursion (search-forward "d") (point)))))
      ;; Without scopes, all guides show.
      (should (equal (indent-guides-tests--rows)
                     '((1 4) (2 4 8) (3 4 8) (4 4 8) (5 4))))
      (setq indent-guides-scope-function (lambda (_) scope))
      (should (equal (indent-guides-tests--rows) '((2 8) (3 8) (4 8))))
      (should (equal (indent-guides-tests--current)
                     '((2 . 2) (3 . 2) (4 . 2))))
      (setq scope nil)
      (insert "x")
      (should-not (indent-guides-tests--rows))
      (setq indent-guides-scope-only nil)
      (should (= (length (indent-guides-tests--rows)) 5)))))

(ert-deftest indent-guides-test-inner-scope ()
  "A function that begins in the middle of a line is the scope there."
  (skip-unless (treesit-ready-p 'javascript t))
  (indent-guides-tests--with-text
      (concat "const f = () => {\n"
              "    a.forEach(function (x) {\n"
              "        b(x);\n"
              "        c(x);\n"
              "    });\n"
              "    a.map((x) => x);\n"
              "    d();\n"
              "};\n")
    (js-ts-mode)
    (indent-guides-mode 1)
    (goto-char (point-min))
    (dolist (expected '(1 2 2 2 2 1 1 1))
      (back-to-indentation)
      (ert-info ((format "Line %d" (line-number-at-pos)))
        (should (= (line-number-at-pos (car (indent-guides--scope (point))))
                   expected)))
      (forward-line 1))))

(ert-deftest indent-guides-test-scope-nodes ()
  "Every language has the default node types, and types are scopes."
  (skip-unless (treesit-available-p))
  (dolist (entry (eval (car (get 'indent-guides-scope-nodes
                                 'standard-value))
                       t))
    (when (treesit-language-available-p (car entry))
      (dolist (type (cdr entry))
        (ert-info ((format "%s: %s" (car entry) type))
          (should (treesit-query-compile (car entry) `((,type) @node)
                                         t))))))
  (skip-unless (treesit-ready-p 'c t))
  (indent-guides-tests--with-text
      (concat "struct a {\n    int b;\n    int c;\n};\n"
              "typedef enum {\n    D,\n    E\n} f;\n")
    (c-ts-mode)
    (indent-guides-mode 1)
    (goto-char (point-min))
    (dolist (expected '(1 1 1 1 5 5 5 5))
      (back-to-indentation)
      (ert-info ((format "Line %d" (line-number-at-pos)))
        (should (= (line-number-at-pos (car (indent-guides--scope (point))))
                   expected)))
      (forward-line 1))))

(ert-deftest indent-guides-test-class-keyword ()
  "The scope is the class, not the keyword that starts it."
  (skip-unless (treesit-ready-p 'javascript t))
  (indent-guides-tests--with-text "class A {\n    b = 1;\n}\n"
    (js-ts-mode)
    (indent-guides-mode 1)
    (let ((indent-guides-scope-lines 1))
      (should (equal (indent-guides--scope (point-min)) '(1 . 23))))))

(ert-deftest indent-guides-test-yaml ()
  "The scope is the block or the list item around point."
  (skip-unless (treesit-ready-p 'yaml t))
  (indent-guides-tests--with-text
      (concat "a: 1\n"
              "b:\n"
              "  c: 1\n"
              "  d:\n"
              "    - e: 1\n"
              "      f: 1\n"
              "      g: 1\n"
              "    - h\n"
              "\n"
              "i:\n"
              "  j: 1\n"
              "  k: 1\n"
              "l:\n"
              "  - m: 1\n"
              "    n: 1\n")
    (yaml-ts-mode)
    (setq indent-guides 2)
    (indent-guides-mode 1)
    ;; The number of dim guides on the lines from `e' to `h' and on the last
    ;; one, for point on each line of the buffer.
    (goto-char (point-min))
    (let ((none '(0 0 0 0 0)) (d '(0 0 0 0 1)) (item '(1 1 1 1 1))
          (i '(1 2 2 1 1)) (l '(1 2 2 1 0)))
      (dolist (expected (list none d d d item item item d d i i i l l l))
        (ert-info ((format "Line %d" (line-number-at-pos)))
          (should (equal (mapcar #'cdr (indent-guides-tests--outside))
                         expected)))
        (forward-line 1))
      ;; The item at the end of the buffer has two lines only.
      (search-backward "m: 1")
      (should (eq (char-after (car (indent-guides--scope (point)))) ?l))
      ;; No scope for this language.
      (let ((indent-guides-scope-nodes
             (cons '(yaml) indent-guides-scope-nodes)))
        (indent-guides-mode 1)
        (forward-line -1)
        (should (equal (mapcar #'cdr (indent-guides-tests--outside))
                       none))))))

(ert-deftest indent-guides-test-flat-brackets ()
  (indent-guides-tests--with-text
      (concat "    a = {\n"
              "        b: [\n"
              "            c,\n"
              "        ],\n"
              "        d: e (f,\n"
              "              (g,\n"
              "               h)),\n"
              "    }\n"
              "    if i:\n"
              "        if j:\n"
              "            k\n")
    (should (equal (indent-guides-tests--rows)
                   '((1 4) (2 4 8) (3 4) (4 4) (5 4 8) (6 4 8) (9 4)
                     (10 4 8))))
    (setq-local indent-guides-flat-brackets '(?\( ?\[ ?\{))
    (should (equal (indent-guides-tests--rows)
                   '((1 4) (2 4) (3 4) (4 4) (5 4) (6 4) (9 4) (10 4 8))))
    ;; The bracket can be left of the first level, and above the window.
    (save-excursion
      (goto-char (point-min))
      (insert "z = {\n")
      (forward-line 1)
      (set-window-start nil (point))
      (should-not (indent-guides-tests--rows))
      (delete-region (point-min) (pos-bol 0)))
    ;; A comment after the bracket does not count.
    (set-syntax-table (copy-syntax-table))
    (modify-syntax-entry ?/ ". 14")
    (modify-syntax-entry ?* ". 23")
    (dolist (test '((" /* 1) f */" (2 4)) (" /* ( */" (2 4))))
      (save-excursion
        (goto-char (point-min))
        (end-of-line)
        (insert (car test)))
      (setq-local indent-guides-flat-brackets '(?\{))
      (should (equal (assq 2 (indent-guides-tests--rows)) (cadr test)))
      (setq-local indent-guides-flat-brackets '(?\())
      (should (equal (assq 2 (indent-guides-tests--rows)) '(2 4 8)))
      (save-excursion
        (goto-char (point-min))
        (search-forward "/*")
        (delete-region (- (point) 3) (line-end-position))))
    ;; The bracket is closed before the block.
    (save-excursion
      (goto-char (point-max))
      (insert "    for l in [\n"
              "            \"m\",\n"
              "            \"n\"]:\n"
              "        if o:\n"
              "            p\n"))
    (setq-local indent-guides-flat-brackets '(?\[))
    (should (equal (last (indent-guides-tests--rows) 4)
                   '((12 4) (13 4) (14 4) (15 4 8))))
    (delete-region (save-excursion (goto-char (point-min))
                                   (search-forward "for l")
                                   (pos-bol))
                   (point-max))
    ;; Only the text of the given brackets.
    (setq-local indent-guides-flat-brackets '(?\())
    (should (equal (indent-guides-tests--rows)
                   '((1 4) (2 4 8) (3 4) (4 4) (5 4 8) (6 4 8) (9 4)
                     (10 4 8))))
    (dolist (value (list "(" '(5 . "(") (let ((l (list 1))) (nconc l l))))
      (setq-local indent-guides-flat-brackets value)
      (should (equal (assq 2 (indent-guides-tests--rows)) '(2 4 8))))))

(ert-deftest indent-guides-test-depth-faces ()
  "Any value of `indent-guides-depth-faces' is harmless."
  (indent-guides-tests--with-text
      (concat (make-string 40 ?\s) "a\n")
    (dolist (faces (list '(success warning error) '(success . 1)
                         '(indent-guides-tests-no-face "a" 5 nil)
                         (make-list 20 'success)
                         (let ((l (list 'error))) (nconc l l))
                         t))
      (let ((indent-guides-depth-faces faces))
        (should (equal (indent-guides-tests--rows)
                       '((0 4 8 12 16 20 24 28 32 36))))))))

(ert-deftest indent-guides-test-spacing ()
  (with-temp-buffer
    (setq-local standard-indent 5)
    (indent-guides-mode 1)
    (should (= indent-guides 5))
    (indent-guides-mode -1)
    (should-not indent-guides)
    (setq indent-guides 3)
    (indent-guides-mode 1)
    (should (= indent-guides 3))
    ;; An explicit value survives.
    (dotimes (_ 2)
      (indent-guides-mode -1)
      (should-not indent-guides))
    (indent-guides-mode 1)
    (should (= indent-guides 3)))
  (with-temp-buffer
    (sh-mode)
    (setq-local sh-basic-offset 3)
    (indent-guides-mode 1)
    (should (= indent-guides 3)))
  (with-temp-buffer
    (python-mode)
    (setq-local python-indent-offset 7)
    (indent-guides-mode 1)
    (should (= indent-guides 7)))
  ;; A function that runs later on the mode hook can set the offset.
  (with-temp-buffer
    (let ((python-mode-hook
           (list #'indent-guides-mode
                 (lambda () (setq-local python-indent-offset 6)))))
      (python-mode))
    (should (= indent-guides 6)))
  (with-temp-buffer
    (emacs-lisp-mode)
    (indent-guides-mode 1)
    (should (= indent-guides lisp-body-indent)))
  (with-temp-buffer
    (js-json-mode)
    (setq-local js-indent-level 3)
    (indent-guides-mode 1)
    (should (= indent-guides 3))))

(ert-deftest indent-guides-test-package-spacing ()
  "The variables of modes that are not part of Emacs."
  (dolist (spec '((coffee-mode . coffee-tab-width)
                  (elixir-mode . elixir-smie-indent-basic)
                  (go-mode . tab-width)
                  (haskell-mode . haskell-indentation-left-offset)
                  (nix-mode . tab-width)
                  (nix-ts-mode . nix-ts-mode-indent-offset)
                  (scala-mode . scala-indent:step)
                  (swift-mode . swift-mode:basic-offset)
                  (web-mode . web-mode-markup-indent-offset)))
    (with-temp-buffer
      (setq major-mode (car spec))
      (set (make-local-variable (cdr spec)) 3)
      (indent-guides-mode 1)
      (should (= indent-guides 3)))))

(ert-deftest indent-guides-test-file-local-spacing ()
  "The mode hook runs before file-local variables are set."
  (dolist (spec '(("python-indent-offset: 3" . 3) ("indent-guides: 5" . 5)
                  ("python-indent-offset: 3; indent-guides: 4" . 4)))
    (with-temp-buffer
      (setq buffer-file-name (expand-file-name "indent-guides-test.py"
                                               temporary-file-directory))
      (insert "# -*- " (car spec) " -*-\n")
      (let ((python-mode-hook '(indent-guides-mode))
            (enable-local-variables :all))
        (python-mode))
      (should (= indent-guides (cdr spec)))
      (set-buffer-modified-p nil)
      (setq buffer-file-name nil))))

(ert-deftest indent-guides-test-syntax-tree ()
  (skip-unless (treesit-ready-p 'python t))
  (indent-guides-tests--with-text
      (concat "class A:\n"
              "    def f(x):\n"
              "        if x:\n"
              "            a^\n"
              "        b\n"
              "        c\n"
              "    def g(x):\n"
              "        d\n")
    (python-ts-mode)
    (setq indent-guides 4)
    (indent-guides-mode 1)
    ;; The `if' has too few lines to be the scope.
    (should (equal (indent-guides-tests--outside)
                   '((2 . 0) (3 . 0) (4 . 0) (5 . 0) (7 . 1))))
    (let ((indent-guides-scope-lines 1))
      (insert "a")
      (should (equal (indent-guides-tests--outside)
                     '((2 . 1) (3 . 1) (4 . 1) (5 . 1) (7 . 1)))))
    (goto-char (point-max))
    (should (equal (indent-guides-tests--outside)
                   '((2 . 0) (3 . 0) (4 . 0) (5 . 0) (7 . 0))))
    ;; An empty line belongs to the function above, and so does a blank one
    ;; unless it is indented like that function.
    (search-backward "def g")
    (beginning-of-line)
    (open-line 1)
    (should (equal (mapcar #'cdr (indent-guides-tests--outside))
                   '(0 0 0 0 0 1)))
    (insert "    ")
    (should (equal (mapcar #'cdr (indent-guides-tests--outside))
                   '(0 0 0 0 0 0)))
    (insert "    ")
    (should (equal (mapcar #'cdr (indent-guides-tests--outside))
                   '(0 0 0 0 0 1)))
    ;; An empty line without text above has none.
    (save-excursion
      (goto-char (point-min))
      (insert "\n")
      (should-not (indent-guides--scope (point-min)))
      (delete-region (point-min) (1+ (point-min))))
    ;; The scope can begin before the accessible portion of the buffer.
    (narrow-to-region (line-beginning-position 0) (point-max))
    (should (equal (indent-guides-tests--outside)
                   '((0 . 0) (1 . 0) (3 . 1))))
    (widen)
    (goto-char (point-min))
    (insert "\n")
    (goto-char (point-min))
    (should (equal (mapcar #'cdr (indent-guides-tests--outside))
                   '(0 0 0 0 0 0)))))

(provide 'indent-guides-tests)

;;; indent-guides-tests.el ends here
