;;; text-area-width-tests.el --- tests for text-area-width  -*- lexical-binding: t -*-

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

(defmacro text-area-width-tests--in-window (&rest body)
  "Run BODY with a buffer with a long line in the only window.
The text area is limited to 20 columns."
  (declare (indent 0) (debug t))
  `(let ((redisplay-skip-initial-frame nil)
         (truncate-partial-width-windows nil))
     (save-window-excursion
       (with-temp-buffer
         (delete-other-windows)
         (insert (make-string 100 ?x) "\n")
         (goto-char (point-min))
         (setq fill-column 20)
         (text-area-width-mode 1)
         (set-window-buffer nil (current-buffer))
         ,@body))))

(defun text-area-width-tests--columns (&optional window)
  "Return the number of characters in the first screen line of WINDOW."
  (- (posn-point (posn-at-x-y 0 1 window))
     (posn-point (posn-at-x-y 0 0 window))))

(defun text-area-width-tests--total (&optional window)
  "Return the sum of the widths of the parts of WINDOW."
  (let ((margins (window-margins window))
        (padding (window-text-area-padding window)))
    (+ (window-body-width window)
       (or (car margins) 0) (or (cdr margins) 0)
       (car padding) (cdr padding))))

(ert-deftest text-area-width-test-columns ()
  (text-area-width-tests--in-window
    (should (= (text-area-width-tests--columns) 20))
    (should (= (text-area-width-tests--total) (window-total-width)))
    (should (= (car (window-text-area-padding)) 0))
    (setq text-area-width 30)
    (redisplay t)
    (should (= (text-area-width-tests--columns) 30))
    (setq text-area-width t
          fill-column 25)
    (redisplay t)
    (should (= (text-area-width-tests--columns) 25))
    ;; Values that set no limit, or one that has no effect.
    (dolist (width (list 0 -5 1000 most-positive-fixnum 'foo nil))
      (setq text-area-width width)
      (redisplay t)
      (should (equal (window-text-area-padding) '(0 . 0)))
      (should (= (window-body-width) (window-total-width))))))

(ert-deftest text-area-width-test-center ()
  (text-area-width-tests--in-window
    (setq text-area-center t)
    (redisplay t)
    (let ((padding (window-text-area-padding)))
      (should (<= 0 (- (cdr padding) (car padding)) 1))
      (should (= (car (window-body-edges)) (car padding))))
    (should (= (text-area-width-tests--columns) 20))))

(ert-deftest text-area-width-test-margins ()
  "The margins that Lisp asks for stay the same."
  (text-area-width-tests--in-window
    (setq text-area-center t)
    (should (equal (window-margins) '(nil)))
    (set-window-margins nil 2 3)
    (should (equal (window-margins) '(2 . 3)))
    (should (= (text-area-width-tests--columns) 20))
    (should (= (text-area-width-tests--total) (window-total-width)))
    (should (= (car (window-body-edges))
               (+ 2 (car (window-text-area-padding)))))
    (text-area-width-mode -1)
    (redisplay t)
    (should (equal (window-margins) '(2 . 3)))
    (should (= (window-body-width) (- (window-total-width) 5)))))

(ert-deftest text-area-width-test-window-configuration ()
  (text-area-width-tests--in-window
    (set-window-margins nil 2 3)
    (let ((configuration (current-window-configuration))
          (state (window-state-get)))
      (with-temp-buffer
        (set-window-buffer nil (current-buffer))
        (should (equal (window-text-area-padding) '(0 . 0)))
        (set-window-configuration configuration))
      (dotimes (_ 2)
        (should (equal (window-margins) '(2 . 3)))
        (should (= (text-area-width-tests--columns) 20))
        (window-state-put state)))))

(ert-deftest text-area-width-test-split ()
  (text-area-width-tests--in-window
    (let ((split-width-threshold (window-total-width)))
      (should (window-splittable-p (selected-window) t))
      (setq split-width-threshold (1+ split-width-threshold))
      (should-not (window-splittable-p (selected-window) t)))
    (set-window-margins nil 1 2)
    (let ((new (split-window-right)))
      (dolist (window (list (selected-window) new))
        (should (equal (window-margins window) '(1 . 2)))
        (should (= (text-area-width-tests--columns window) 20))
        ;; The left window ends with the border.
        (should (<= (text-area-width-tests--total window)
                    (window-total-width window))))
      (delete-window new))
    (should (= (text-area-width-tests--columns) 20))
    (should (= (text-area-width-tests--total) (window-total-width)))))

(ert-deftest text-area-width-test-line-numbers ()
  "Line numbers are not part of the limit."
  (text-area-width-tests--in-window
    (goto-char (point-max))
    (dotimes (_ 1200)
      (insert (make-string 30 ?y) "\n"))
    (setq display-line-numbers t)
    ;; The numbers take two columns more than the digits of the last one
    ;; in the window.
    (pcase-dolist (`(,line . ,digits) '((1 . 2) (500 . 3) (1100 . 4) (1 . 2)))
      (goto-char (point-min))
      (forward-line (1- line))
      (set-window-start nil (point))
      (redisplay t)
      (should (= (window-body-width) (+ 21 digits 2))))
    (setq display-line-numbers nil)
    (redisplay t)
    (should (= (window-body-width) 21))))

(ert-deftest text-area-width-test-window-start ()
  "The window starts at the start of a screen line after a change."
  (text-area-width-tests--in-window
    (insert (make-string 2000 ?y))
    (goto-char 200)
    (set-window-start nil 141)
    (redisplay t)
    (should (= (window-start) 141))
    (setq text-area-width 30)
    (redisplay t)
    (should (= (% (1- (window-start)) 30) 0))))

(ert-deftest text-area-width-test-mouse ()
  "A click beside the text is on the text, but not on a link."
  (text-area-width-tests--in-window
    (setq text-area-center t)
    (put-text-property (point-min) (point-max) 'follow-link t)
    (redisplay t)
    (let* ((left (car (window-text-area-padding)))
           (beside (posn-at-x-y 3 0 nil t))
           (text (posn-at-x-y (+ left 3) 0 nil t))
           (right (posn-at-x-y (+ left 30) 1 nil t)))
      (dolist (posn (list beside text right))
        (should-not (posn-area posn)))
      (should (= (posn-point beside) 1))
      (should (= (posn-point text) 4))
      (should (equal (car (posn-x-y beside)) (- 3 left)))
      (should (equal (car (posn-x-y right)) 30))
      (should (mouse-on-link-p text))
      (should-not (mouse-on-link-p beside))
      (should-not (mouse-on-link-p right)))))

(ert-deftest text-area-width-test-mode ()
  (let ((default (default-value 'text-area-width)))
    (unwind-protect
        (with-temp-buffer
          (text-area-width-mode 1)
          (should (eq text-area-width t))
          (should (eq text-area-border 'right))
          (should (characterp display-fill-column-indicator-character))
          (should-not display-fill-column-indicator)
          (should (memq 'text-area-width-mode local-minor-modes))
          (text-area-width-mode -1)
          (should-not text-area-width-mode)
          (should (eq text-area-width t))
          (setq-default text-area-width 70)
          (text-area-width-mode 1)
          (should (eql text-area-width 70)))
      (setq-default text-area-width default))))

(ert-deftest text-area-width-test-only-in-mode ()
  "The width has no effect without the mode, and survives turning it off."
  (text-area-width-tests--in-window
    (setq text-area-width 30)
    (dotimes (_ 2)
      (text-area-width-mode -1)
      (redisplay)
      (should (equal (window-text-area-padding) '(0 . 0)))
      (text-area-width-mode 1)
      (redisplay)
      (should (= (text-area-width-tests--columns) 30)))
    (let ((default (default-value 'text-area-width)))
      (unwind-protect
          (with-temp-buffer
            (setq-default text-area-width 25)
            (insert (make-string 100 ?x))
            (set-window-buffer nil (current-buffer))
            (redisplay t)
            (should (equal (window-text-area-padding) '(0 . 0)))
            (text-area-width-mode 1)
            (redisplay t)
            (should (= (text-area-width-tests--columns) 25)))
        (setq-default text-area-width default)))))

(provide 'text-area-width-tests)

;;; text-area-width-tests.el ends here
