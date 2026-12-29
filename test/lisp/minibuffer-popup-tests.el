;;; minibuffer-popup-tests.el --- tests for minibuffer-popup.el  -*- lexical-binding: t -*-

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

(require 'cl-lib)
(require 'ert)
(require 'minibuffer-popup)

(defun minibuffer-popup-tests--read (function)
  "Let `completing-read' call FUNCTION with `minibuffer-popup-mode' on.
Return what `read-minibuffer-window-function' is meanwhile."
  (let ((completing-read-function
         (lambda (&rest _) (funcall function))))
    (unwind-protect
        (progn
          (minibuffer-popup-mode)
          (completing-read "" nil))
      (minibuffer-popup-mode -1))))

(ert-deftest minibuffer-popup-tests-mode ()
  (let ((function (default-value 'completing-read-function)))
    (minibuffer-popup-mode)
    (should-not (equal function (default-value 'completing-read-function)))
    (minibuffer-popup-mode -1)
    (should (equal function (default-value 'completing-read-function)))))

(ert-deftest minibuffer-popup-tests-text-terminal ()
  "On a text terminal, commands use the ordinary minibuffer."
  (skip-when (display-graphic-p))
  (let ((frames (frame-list)))
    (minibuffer-popup-mode)
    (unwind-protect (should-not (minibuffer-popup--window))
      (minibuffer-popup-mode -1))
    (should (equal frames (frame-list)))))

(ert-deftest minibuffer-popup-tests-single-read ()
  "What is read during a completion does not use the popup."
  (skip-when (display-graphic-p))
  (minibuffer-popup-tests--read
   (lambda ()
     (should (functionp read-minibuffer-window-function))
     (should-not (funcall read-minibuffer-window-function))
     (should-not read-minibuffer-window-function)))
  (should-not read-minibuffer-window-function))

(ert-deftest minibuffer-popup-tests-frame-commands ()
  "In the popup, commands for a frame are remapped."
  (minibuffer-popup-mode)
  (unwind-protect
      (with-temp-buffer
        (should-not (command-remapping 'delete-frame))
        (set-frame-parameter nil 'minibuffer-popup t)
        (minibuffer-popup--setup)
        (should (eq (command-remapping 'tab-next)
                    'minibuffer-popup--tab-next))
        (should (eq (get 'minibuffer-popup--tab-next 'repeat-map)
                    (get 'tab-next 'repeat-map)))
        (should-not (command-remapping 'next-line)))
    (set-frame-parameter nil 'minibuffer-popup nil)
    (minibuffer-popup-mode -1)))

(ert-deftest minibuffer-popup-tests-resize-unused ()
  "A frame that is not a popup in use keeps its size."
  (unwind-protect
      (cl-letf (((symbol-function 'frame-parent)
                 (lambda (&rest _) (selected-frame)))
                ((symbol-function 'minibuffer-popup--fit)
                 (lambda (_) (ert-fail "Fitted"))))
        (set-frame-parameter nil 'minibuffer-popup t)
        (minibuffer-popup--resize (selected-frame)))
    (set-frame-parameter nil 'minibuffer-popup nil)))

(provide 'minibuffer-popup-tests)

;;; minibuffer-popup-tests.el ends here
