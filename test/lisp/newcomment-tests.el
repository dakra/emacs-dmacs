;;; newcomment-tests.el --- Tests for newcomment.el  -*- lexical-binding:t -*-

;; Copyright (C) 2021-2026 Free Software Foundation, Inc.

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

(require 'ert)

(ert-deftest test-uncomment-space-comment-continue ()
  (let ((comment-style 'multi-line)
        (comment-continue "   ")
        (text "  a\n  b"))
    (should
     (equal text
            (with-temp-buffer
              (c-mode)
              (insert text)
              (comment-region (point-min) (point-max))
              (uncomment-region (point-min) (point-max))
              (buffer-string))))))

(ert-deftest newcomment-tests-comment-folded-text ()
  "Test that `comment-region' comments the lines of folded text."
  (with-temp-buffer
    (emacs-lisp-mode)
    (add-to-invisibility-spec '(fold . t))
    (insert "(progn\n  (let ((x 1)\n        (y 2))\n    (foo)))\n")
    (goto-char (point-min))
    (search-forward "(x 1)")
    (let ((overlay (make-overlay (point) (- (point-max) 3))))
      (overlay-put overlay 'invisible 'fold)
      (overlay-put overlay 'display "2 lines"))
    (comment-region 8 (point-max))
    (should (equal (buffer-string) "(progn
  ;; (let ((x 1)
  ;;       (y 2))
  ;;   (foo)))
"))))

;;; newcomment-tests.el ends here
