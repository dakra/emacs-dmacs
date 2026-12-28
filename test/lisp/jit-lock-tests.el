;;; jit-lock-tests.el --- tests for jit-lock  -*- lexical-binding:t -*-

;; Copyright (C) 2016-2027 Free Software Foundation, Inc.

;; Author: Dmitry Gutov <dgutov@yandex.ru>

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

;;; Code:

(require 'jit-lock)
(require 'ert-x)

(defun jit-lock-tests--setup-buffer ()
  (setq font-lock-defaults '(nil t))
  (let (noninteractive)
    (font-lock-mode)))

(ert-deftest jit-lock-fontify-now-fontifies-a-new-buffer ()
  (ert-with-test-buffer (:name "xxx")
    (jit-lock-tests--setup-buffer)
    (insert "xyz")
    (jit-lock-fontify-now (point-min) (point-max))
    (should-not (text-property-not-all (point-min) (point-max) 'fontified t))))

(ert-deftest jit-lock-fontify-now-mends-the-gaps ()
  (ert-with-test-buffer (:name "xxx")
    (jit-lock-tests--setup-buffer)
    (insert "aaabbbcccddd")
    (with-silent-modifications
      (put-text-property 1 4 'fontified t)
      (put-text-property 7 10 'fontified t))
    (jit-lock-fontify-now (point-min) (point-max))
    (should-not (text-property-not-all (point-min) (point-max) 'fontified t))))

(ert-deftest jit-lock-fontify-now-does-not-refontify-unnecessarily ()
  (ert-with-test-buffer (:name "xxx")
    (setq font-lock-defaults
          (list '(((lambda () (error "Don't call me")))) t))
    (let (noninteractive)
      (font-lock-mode))
    (insert "aaa")
    (with-silent-modifications
      (put-text-property (point-min) (point-max) 'fontified t))
    (jit-lock-fontify-now (point-min) (point-max))))

(ert-deftest jit-lock-chunk-end-invisible-text ()
  "A chunk ends at the first line that starts in invisible text."
  (dolist (hide (list (lambda (beg end)
                        (overlay-put (make-overlay beg end) 'invisible t))
                      (lambda (beg end)
                        (put-text-property beg end 'invisible t))))
    (with-temp-buffer
      (insert "* One\nfirst\n* Two\n")
      (let ((fold (1- (point))))
        (insert (make-string 3000 ?a) "\n" (make-string 3000 ?b))
        (funcall hide fold (point))
        (insert "\n* Three\n")
        (should (= (jit-lock--chunk-end (point-min)) (1+ fold)))
        ;; From the newline that starts the invisible text.
        (should (= (jit-lock--chunk-end fold) (1+ fold)))))))

(ert-deftest jit-lock-chunk-end-invisible-markup ()
  "Invisible text inside of lines does not end a chunk."
  (with-temp-buffer
    (dotimes (_ 200)
      (insert "some " (propertize "*" 'invisible t) "bold"
              (propertize "*" 'invisible t) " text\n"))
    (should (= (jit-lock--chunk-end (point-min))
               (+ (point-min) jit-lock-chunk-size)))
    (let ((jit-lock-chunk-size 100000))
      (should (= (jit-lock--chunk-end (point-min)) (point-max))))))

;;; jit-lock-tests.el ends here
