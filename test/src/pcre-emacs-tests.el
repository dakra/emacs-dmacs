;;; pcre-emacs-tests.el --- tests for pcre-emacs.c -*- lexical-binding: t -*-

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
(require 'cl-lib)

(defmacro pcre-tests--with-text (text &rest body)
  "Evaluate BODY in a buffer with TEXT, with point at its start."
  (declare (indent 1) (debug t))
  `(progn
     (skip-unless (pcre-available-p))
     (with-temp-buffer
       (insert ,text)
       (goto-char (point-min))
       ,@body)))

;;; Strings and syntax

(ert-deftest pcre-tests-reader ()
  (should (equal-including-properties #"\d+" (propertize "\\d+" 'pcre t)))
  (should (equal #"a\"b\\" "a\\\"b\\\\"))
  (should (equal #"é\(" "é\\("))
  (should (equal #"" ""))
  (should (equal (read "(#\"a b\" c)") '("a b" c)))
  (should-error (read "#\"a") :type 'end-of-file)
  (should-error (read "#\"a\\\"") :type 'end-of-file))

(ert-deftest pcre-tests-print ()
  (dolist (regexp (list #"\d+" #"a\"b" #"é\\" (pcre "a\"b") (pcre "a\\")
                        (pcre "a\nb") (concat #"a" "b") (concat #"a" #"b")
                        (propertize #"a" 'face 'bold)))
    (dolist (print-escape-newlines '(nil t))
      (dolist (print-escape-multibyte '(nil t))
        (should (equal-including-properties
                 regexp (read (prin1-to-string regexp)))))))
  (should (equal (prin1-to-string #"\d+\"") "#\"\\d+\\\"\""))
  (should (equal (format "%s" #"\d") "\\d")))

(ert-deftest pcre-tests-print-compatible ()
  (let ((print-pcre-syntax nil))
    (should (equal (prin1-to-string #"\d") "#(\"\\\\d\" 0 2 (pcre t))"))))

(ert-deftest pcre-tests-compile-literal ()
  "The byte compiler keeps the syntax of regexps."
  (ert-with-temp-file file
    :suffix ".el"
    :text ";;; -*- lexical-binding: t -*-
\(defconst pcre-tests--a #\"\\d+\\\"é\")
\(defun pcre-tests--b () (list #\"x\\d\" \"x\\\\d\" (pcre \"y\\\\d\")))"
    (let ((elc (concat file "c")))
      (unwind-protect
          (progn
            (should (byte-compile-file file))
            (load elc nil t t)
            (should (equal-including-properties
                     (symbol-value 'pcre-tests--a)
                     (pcre "\\d+\\\"é")))
            (should (equal (mapcar #'pcre-regexp-p (funcall (intern "pcre-tests--b")))
                           '(t nil t))))
        (delete-file elc)))))

(ert-deftest pcre-tests-pcre ()
  (let* ((string (propertize "a" 'face 'bold))
         (regexp (pcre string)))
    (should-not (eq string regexp))
    (should (equal (text-properties-at 0 string) '(face bold)))
    (should (equal (text-properties-at 0 regexp) '(pcre t))))
  (should (pcre-regexp-p #"a"))
  (should (pcre-regexp-p (concat #"a" #"b")))
  (should-not (pcre-regexp-p "a"))
  (should-not (pcre-regexp-p 'a))
  (should-error (pcre-regexp-p (concat #"a" "b")) :type 'invalid-regexp)
  (should-error (string-match (concat #"a" "b") "ab") :type 'invalid-regexp))

(ert-deftest pcre-tests-quote ()
  (skip-unless (pcre-available-p))
  (let ((string "a.b*c+?[](){}|^$\\é-# \n/")
        (case-fold-search nil))
    (should (pcre-regexp-p (pcre-quote string)))
    (should (equal (string-match (concat #"\A" (pcre-quote string) #"\z")
                                 string)
                   0)))
  ;; The result of `regexp-quote' is always an Emacs regexp.
  (should-not (pcre-regexp-p (regexp-quote #"a|b")))
  (should-not (pcre-regexp-p (regexp-quote #"a.b")))
  (should-not (pcre-regexp-p (regexp-quote (concat "a" #"b")))))

(ert-deftest pcre-tests-errors ()
  (skip-unless (pcre-available-p))
  (should (equal (should-error (string-match #"é(b" "") :type 'invalid-regexp)
                 '(invalid-regexp
                   "Missing closing parenthesis (at character 3)")))
  (should-error (string-match (pcre "\xe9") "é") :type 'invalid-regexp)
  (should-error (string-match #"\C" "a") :type 'invalid-regexp)
  ;; The cache has no broken entry after an error.
  (should-error (string-match #"é(b" "") :type 'invalid-regexp)
  (should-error (string-match #"(?:a|a)*d?z?[yz]"
                              (make-string 100 ?a)))
  ;; Too much for the stack of the compiled code, but not for the
  ;; interpreter.
  (should (equal (string-match #"(?s)(?:.)*x" (concat (make-string 100000 ?a)
                                                      "x"))
                 0)))

;;; Matching

(ert-deftest pcre-tests-same-text-both-syntaxes ()
  "The two kinds of regexps have separate entries in the cache."
  (skip-unless (pcre-available-p))
  (dotimes (_ 2)
    (should (equal (string-match "a+(b)" "aa(b)") 0))
    (should (equal (string-match #"a+(b)" "aa(b) aab") 6))
    (should (equal (string-match "\\(b\\)" "(b)") 1))
    (should (equal (string-match #"\(b\)" "(b)") 0))
    ;; A regexp without special characters in the syntax of Emacs.
    (should (equal (pcre-tests--with-text "x{2} xx"
                     (re-search-forward #"x{2}"))
                   8))))

(ert-deftest pcre-tests-case ()
  (skip-unless (pcre-available-p))
  (let ((case-fold-search t))
    (should (string-match #"äb" "ÄB"))
    (should (string-match #"[[:upper:]]" "a")))
  (let ((case-fold-search nil))
    (should-not (string-match #"äb" "ÄB"))
    (should (string-match #"(?i)äb" "ÄB"))))

(ert-deftest pcre-tests-multibyte ()
  (skip-unless (pcre-available-p))
  (should (equal (string-match #"\w+$" "- größe") 2))
  (should (equal (match-end 0) 7))
  ;; Unibyte text has bytes, not characters.
  (should (equal (string-match #"[^a]" "a\xc3\xa9") 1))
  (should (equal (match-end 0) 2))
  (should (equal (string-match #"\xe9" "a\xe9") 1))
  (should (equal (string-match (pcre "\xe9") "a\xe9") 1))
  (should (equal (string-match #"[aä]b" "xab") 1))
  (should (equal (string-match #"ä" "x\xe4") 1))
  (should-not (string-match #"ä" "\xc3\xa4"))
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert (make-string 100 #x80))
    (should-not (re-search-backward #"語" nil t)))
  ;; Nothing matches raw bytes in multibyte text.
  (let ((text (string-to-multibyte "a\xe9 b")))
    (should (equal (string-match #"[^a]" text) 2))
    (should (equal (string-match #"b" text) 3))
    (should-not (string-match #"a. b" text))))

(ert-deftest pcre-tests-unibyte ()
  "Escapes for characters that are not bytes, in unibyte text."
  (should-not (string-match #"\x{2014}|\d" "abc"))
  (should (equal (string-match #"\x{2014}|\d" "ab1") 2))
  (should (equal (regexp-opt-depth #"\x{2014}(a)") 1))
  (should (equal (regexp-opt-depth (pcre "\xff(a)")) 1)))

(ert-deftest pcre-tests-match-data ()
  (pcre-tests--with-text "foo bar"
    (should (re-search-forward #"(?<first>o+)(x)? (b)"))
    (should (equal (match-data t)
                   (list 2 6 2 4 nil nil 5 6 (current-buffer))))
    (save-match-data
      (should (looking-at-p #"(a)")))
    (should (equal (match-beginning 0) 2))
    (replace-match "[\\3\\1]")
    (should (equal (buffer-string) "f[boo]ar"))
    ;; Many groups.
    (goto-char (point-min))
    (should (looking-at (pcre (mapconcat #'identity (make-list 200 "()")))))
    (should (equal (match-beginning 200) 1)))
  (should (equal (replace-regexp-in-string #"(?<=a)(\d)" "<\\1>" "a1 b2 a3")
                 "a<1> b2 a<3>")))

(ert-deftest pcre-tests-lines ()
  (pcre-tests--with-text "ab\ncd\n"
    (should (equal (cl-loop while (re-search-forward #"^" nil t)
                            collect (point)
                            until (eobp) do (forward-char))
                   '(1 4 7)))
    (goto-char (point-min))
    (should (equal (re-search-forward #".$") 3))
    (should (equal (re-search-forward #"\z") 7))
    (goto-char (point-min))
    (should-not (re-search-forward #"b.c" nil t))
    (should (re-search-forward #"(?s)b.c"))))

(ert-deftest pcre-tests-bound ()
  "A match cannot end after the bound, but assertions can look past it."
  (pcre-tests--with-text "foobar baz"
    (should (equal (re-search-forward #"\w+" 4) 4))
    (goto-char (point-min))
    (should-not (re-search-forward #"\w+\b" 4 t))
    (should-not (re-search-forward #"foo$" 4 t))
    (should (re-search-forward #"foo(?=bar)" 4 t))
    (goto-char (point-min))
    ;; Patterns that cannot be put into a group as they are.
    (should (equal (re-search-forward #"(?x) \w+ # name" 4) 4))
    (goto-char (point-min))
    (should (equal (re-search-forward #"(*NO_JIT)\w+" 4) 4))
    ;; \G stays at the start of the search.
    (goto-char (point-min))
    (should-not (re-search-forward #"foobar|\Go" 4 t)))
  ;; There are many ways to match this, all of which end after the bound.
  (pcre-tests--with-text (apply #'concat (make-list 30 "lorem ipsum "))
    (should (equal (re-search-forward #"(?:[a-z]+ *)+" 50) 50))
    (goto-char 200)
    (should (equal (re-search-backward #"(?:[a-z]+ *)+") 199))))

(ert-deftest pcre-tests-backward ()
  (pcre-tests--with-text "foo bar foo barbar"
    (goto-char (point-max))
    (should (equal (re-search-backward #"(bar)") 16))
    (should (equal (re-search-backward #"\bbar") 13))
    ;; Like with other regexps, the match with the last start wins, and it
    ;; does not extend past point.
    (goto-char 15)
    (should (equal (re-search-backward #"\w+") 14))
    (should (equal (match-end 0) 15))
    (should-not (re-search-backward #"foo" 10 t))
    (should (equal (re-search-backward #"foo" 9 t) 9))
    (should (equal (re-search-backward #"(?<=foo )b") 5))))

(ert-deftest pcre-tests-looking-at ()
  (pcre-tests--with-text "foobar"
    (should-not (looking-at #"bar"))
    (goto-char 4)
    (should (looking-at #"(?<=foo)bar\z"))
    (should-not (looking-at #"\A"))
    (narrow-to-region 4 7)
    (should-not (looking-at #"(?<=foo)bar"))
    (should (looking-at #"\Abar")))
  ;; A raw byte does not match, and neither does what follows it.
  (pcre-tests--with-text (string-to-multibyte "\xe9 a")
    (should-not (looking-at #"\s*a"))))

(ert-deftest pcre-tests-looking-back ()
  (pcre-tests--with-text "foo barr"
    (goto-char 7)
    (should (looking-back #"ba" (point-min)))
    (should-not (looking-back #"b" (point-min)))
    (should (looking-back #"foo|[a-z]+" (point-min) t))
    (should (equal (match-beginning 0) 5))
    ;; The text after point counts.
    (should-not (looking-back #"ba\b" (point-min)))
    (should-not (looking-back #"ba$" (point-min)))
    (should (looking-back #"ba(?=rr)" (point-min)))
    ;; Regexps that cannot be put in a group as they are.
    (should (looking-back #"(?x)ba # x" (point-min)))
    (should (looking-back #"\Qba" (point-min)))
    (should (looking-back #"(*UCP)ba" (point-min))))
  (pcre-tests--with-text "x(a(b)c)"
    (goto-char (point-max))
    (should (looking-back #"\((?:[^()]+|(?R))*\)" (point-min)))
    (should (equal (match-beginning 0) 2))
    ;; Other searches are not affected, such as those of the debugger.
    (let (found)
      (should-error
       (handler-bind ((error (lambda (_) (setq found (string-match #"o" "foo")))))
         (looking-back #"(bad" (point-min))))
      (should (equal found 1)))))

(ert-deftest pcre-tests-nested-repetition ()
  "Regexps that can match the text before a bound in very many ways."
  (pcre-tests--with-text (string-join (make-list 40 "lorem ipsum") " ")
    (let ((regexp #"(?:[a-z]+ *)+"))
      (should (equal (re-search-forward regexp 200) 200))
      (should (looking-back regexp (point-min)))
      (goto-char (point-min))
      ;; What follows the bound decides here.
      (should-error (re-search-forward (concat regexp #"\b") 201))
      (should (equal (point) (point-min))))))

(ert-deftest pcre-tests-gap ()
  "Matches are the same wherever the gap is."
  (pcre-tests--with-text "aé1\nbé2\ncé3 xyz\n"
    (dotimes (i (point-max))
      (goto-char (1+ i))
      (insert "?")
      (delete-char -1)
      (goto-char 5)
      (should (looking-at #"^bé\d$"))
      (should (re-search-forward #"(?<=é)\d (x)"))
      (should (equal (match-beginning 1) 13))
      (should (re-search-backward #"^aé"))
      (should (equal (point) 1))))
  (pcre-tests--with-text (make-string 3000 ?語)
    (dolist (gap '(470 471 1200))
      (goto-char gap)
      (insert "?")
      (delete-char -1)
      (goto-char 800)
      (should (looking-at #"語")))))

(ert-deftest pcre-tests-gap-nested ()
  "A PCRE search in the middle of another search leaves the gap alone."
  (pcre-tests--with-text (mapconcat (lambda (i) (format "word%03d other\n" i))
                                    (number-sequence 1 200) "")
    (goto-char 1400)
    (insert "?")
    (delete-char -1)
    (setq-local parse-sexp-lookup-properties t)
    (setq-local syntax-propertize-function
                (lambda (beg end)
                  (goto-char beg)
                  (should-not (re-search-forward #"zz\d" end t))))
    (goto-char (point-min))
    (dotimes (i 200)
      (should (re-search-forward "\\_<word\\([0-9]+\\)\\_>" nil t))
      (should (equal (string-to-number (match-string 1)) (1+ i))))))

(ert-deftest pcre-tests-long-text ()
  "Searches that go through the text in several blocks."
  (let* ((filler (make-string 5000 ?é))
         (n (length filler)))
    (pcre-tests--with-text (concat filler "a1 a22 " filler)
      (should (equal (re-search-forward #"a\d+") (+ n 3)))
      (goto-char (point-max))
      (should (equal (re-search-backward #"a\d+") (+ n 4)))
      (should (equal (match-end 0) (+ n 7)))
      (goto-char (point-min))
      (should (equal (re-search-forward #"é a|(?<=2) (?=é)") (+ n 8)))
      ;; \G is the start of the search, not of a block.
      (goto-char (point-min))
      (should-not (re-search-forward #"\Ga" nil t))
      (goto-char (1+ n))
      (should (re-search-forward #"\Ga" nil t))))
  ;; Verbs that change where the search goes on.
  (dolist (n '(10 240 500))
    (pcre-tests--with-text (concat "ac" (make-string n ?x)
                                   "\"aaaaaaaaaaa foo aaaaaaaaaaa\" ab")
      (should-not (re-search-forward #"\"[^\"]*\"(*SKIP)(*F)|foo" nil t))
      (should-not (re-search-forward #"a(*COMMIT)b" nil t)))))

(ert-deftest pcre-tests-group-outside-match ()
  (skip-unless (pcre-available-p))
  (pcase-dolist (`(,regexp ,text ,expected)
                 '((#"(?<=(f))o" "foo" "f<f>o")
                   (#"(f)\Ko" "foo foo" "f<f>o f<f>o")
                   (#"a(?=(b))" "xabab" "x<b>b<b>b")
                   (#"(?=(b))" "ab" "a<b>b")
                   (#"(o)" "foo" "f<o><o>")))
    (should (equal (replace-regexp-in-string regexp "<\\1>" text) expected))
    (pcre-tests--with-text text
      (let (parts)
        (while (re-search-forward regexp nil t)
          (push (match-substitute-replacement "<\\1>") parts)
          (replace-match (car parts) t t)
          (unless (eobp)
            (forward-char)))
        (should parts)
        (should (seq-every-p (lambda (part) (string-match-p "<[fbo]>" part))
                             parts))))
    (should (string-match regexp text))
    (let ((data (match-data)))
      (should (equal (match-substitute-replacement "<\\1>" nil nil text)
                     (substring expected (match-beginning 0)
                                (+ (match-beginning 0) 3))))
      (should (equal data (match-data)))))
  ;; A function gets the match only.
  (should (equal (replace-regexp-in-string #"(\w)=(\w)(?=(;))"
                                           (lambda (match)
                                             (concat (match-string 2 match)
                                                     (match-string 1 match)))
                                           "a=b;c=d;" t t)
                 "ba;dc;"))
  (should (equal (replace-regexp-in-string #"a(?=(b))" "X" "abab" t t nil 2)
                 "Xb"))
  (should (equal (replace-regexp-in-string #"(?<=a)(b)(?=(c))" "X" "abc" t t 1)
                 "aXc"))
  (should-error (replace-regexp-in-string #"(f)\Ko" "" "foo" t t 1))
  (should-error (replace-regexp-in-string #"a(?=(b))" "" "ab" t t 1)))

(ert-deftest pcre-tests-regexp-opt-depth ()
  (skip-unless (pcre-available-p))
  (should (equal (regexp-opt-depth #"(a)(?:b)[(](?<n>c)|\((d)") 3))
  (should (equal (regexp-opt-depth #"(?x)(a) # (b)") 1))
  (should (equal (regexp-opt-depth #"a") 0)))

(provide 'pcre-emacs-tests)
;;; pcre-emacs-tests.el ends here
