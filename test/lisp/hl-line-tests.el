;;; hl-line-tests.el --- Test suite for hl-line. -*- lexical-binding: t -*-

;; Copyright (C) 2022-2027 Free Software Foundation, Inc.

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
(require 'hl-line)

(defmacro hl-line-tests-with-buffers (&rest body)
  "Run BODY with `first' and `second' bound to buffers with two lines.
The selected window shows `first'.  Restore the options and turn the
modes off afterwards."
  (declare (indent 0) (debug t))
  `(let ((hl-line-sticky-flag hl-line-sticky-flag)
         (global-hl-line-sticky-flag global-hl-line-sticky-flag)
         (first (generate-new-buffer "hl-line-first"))
         (second (generate-new-buffer "hl-line-second")))
     (save-window-excursion
       (unwind-protect
           (progn
             (dolist (buffer (list first second))
               (with-current-buffer buffer
                 (insert "one\ntwo\n")
                 (goto-char (point-min))))
             (switch-to-buffer first)
             ,@body)
         (global-hl-line-mode -1)
         (kill-buffer first)
         (kill-buffer second)))))

(defun hl-line-tests-highlight (buffer)
  "Return what redisplay is told to highlight in BUFFER."
  (buffer-local-value 'redisplay--current-line buffer))

(defun hl-line-tests-overlays (buffer)
  "Return the bounds of the highlighted overlays in BUFFER."
  (with-current-buffer buffer
    (delq nil (mapcar (lambda (o)
                        (and (memq (overlay-get o 'face)
                                   '(hl-line hl-line-nonselected))
                             (cons (overlay-start o) (overlay-end o))))
                      (overlays-in (point-min) (point-max))))))

(defun hl-line-tests-update ()
  "Do what a command and redisplay do."
  (run-hooks 'post-command-hook)
  (walk-windows (lambda (window)
                  (run-hook-with-args 'pre-redisplay-functions window))))

(ert-deftest hl-line-tests-local ()
  (hl-line-tests-with-buffers
    (setq hl-line-sticky-flag t)
    (hl-line-mode 1)
    (should (equal (hl-line-tests-highlight first) '(hl-line t -50)))
    (should-not (hl-line-tests-highlight second))
    (should-not (hl-line-tests-overlays first))
    (setq hl-line-sticky-flag nil)
    (hl-line-tests-update)
    (should (equal (hl-line-tests-highlight first) '(hl-line nil -50)))
    (hl-line-mode -1)
    (should-not (hl-line-tests-highlight first))))

(ert-deftest hl-line-tests-local-options ()
  (hl-line-tests-with-buffers
    (hl-line-mode 1)
    (with-current-buffer second
      (hl-line-mode 1))
    (let ((face hl-line-face))
      (unwind-protect
          (progn
            (customize-set-variable 'hl-line-face 'region)
            (should (eq (car (hl-line-tests-highlight first)) 'region))
            (should (eq (car (hl-line-tests-highlight second)) 'region)))
        (customize-set-variable 'hl-line-face face)))
    (let ((flag hl-line-sticky-flag))
      (unwind-protect
          (progn
            (customize-set-variable 'hl-line-sticky-flag nil)
            (should (hl-line-tests-highlight first))
            (should-not (hl-line-tests-highlight second)))
        (customize-set-variable 'hl-line-sticky-flag flag)))
    (text-mode)
    (should-not (hl-line-tests-highlight first))))

(ert-deftest hl-line-tests-global ()
  (hl-line-tests-with-buffers
    (set-window-buffer (split-window) second)
    (dolist (test '((nil hl-line nil -50)
                    (t hl-line t -50)
                    (all hl-line t -50)
                    (window hl-line hl-line-nonselected (nil . 100))))
      (setq global-hl-line-sticky-flag (car test))
      (global-hl-line-mode 1)
      (should (equal (hl-line-tests-highlight first) (cdr test)))
      (should (equal (hl-line-tests-highlight second) (cdr test)))
      (global-hl-line-mode -1)
      (should-not (hl-line-tests-highlight first))
      (should-not (hl-line-tests-highlight second)))))

(ert-deftest hl-line-tests-global-buffers ()
  (hl-line-tests-with-buffers
    (let ((global-hl-line-buffers "first"))
      (set-window-buffer (split-window) second)
      (global-hl-line-mode 1)
      (should (hl-line-tests-highlight first))
      (should-not (hl-line-tests-highlight second)))
    (hl-line-tests-update)
    (should (hl-line-tests-highlight second))
    ;; The mode can be off in a single buffer.
    (setq-local global-hl-line-mode nil)
    (hl-line-tests-update)
    (should-not (hl-line-tests-highlight first))))

(ert-deftest hl-line-tests-local-and-global ()
  (hl-line-tests-with-buffers
    (setq hl-line-sticky-flag t
          global-hl-line-sticky-flag nil)
    (global-hl-line-mode 1)
    (hl-line-mode 1)
    (hl-line-tests-update)
    (should (equal (hl-line-tests-highlight first) '(hl-line t -50)))
    (global-hl-line-mode -1)
    (should (hl-line-tests-highlight first))
    (global-hl-line-mode 1)
    (hl-line-mode -1)
    (hl-line-tests-update)
    (should (equal (hl-line-tests-highlight first) '(hl-line nil -50)))))

(ert-deftest hl-line-tests-range-function ()
  "A buffer with `hl-line-range-function' has an overlay."
  (hl-line-tests-with-buffers
    (hl-line-mode 1)
    (setq-local hl-line-range-function (lambda () (cons 2 3)))
    (hl-line-tests-update)
    (should-not (hl-line-tests-highlight first))
    (should (equal (hl-line-tests-overlays first) '((2 . 3))))
    (setq hl-line-range-function nil)
    (hl-line-tests-update)
    (should (hl-line-tests-highlight first))
    (should-not (hl-line-tests-overlays first))
    (hl-line-mode -1)
    (setq hl-line-range-function (lambda () (cons 2 3)))
    (dolist (flag '(nil t all window))
      (setq global-hl-line-sticky-flag flag)
      (global-hl-line-mode 1)
      (hl-line-tests-update)
      (should-not (hl-line-tests-highlight first))
      (should (equal (hl-line-tests-overlays first) '((2 . 3))))
      (global-hl-line-mode -1)
      (should-not (hl-line-tests-overlays first)))))

(ert-deftest hl-line-tests-range-function-other-buffer ()
  "The overlay goes away when another buffer is selected."
  (hl-line-tests-with-buffers
    (setq hl-line-sticky-flag nil
          global-hl-line-sticky-flag nil)
    (setq-local hl-line-range-function (lambda () (cons 2 3)))
    (dolist (mode '(global-hl-line-mode hl-line-mode))
      (switch-to-buffer second)
      (funcall mode 1)
      (switch-to-buffer first)
      (funcall mode 1)
      (hl-line-tests-update)
      (should (equal (hl-line-tests-overlays first) '((2 . 3))))
      (switch-to-buffer second)
      (hl-line-tests-update)
      (should-not (hl-line-tests-overlays first))
      (should (hl-line-tests-highlight second))
      (global-hl-line-mode -1))))

(ert-deftest hl-line-tests-unhighlight-keeps-global ()
  "Clearing the highlight of the local mode keeps that of the global mode."
  (hl-line-tests-with-buffers
    (setq global-hl-line-sticky-flag t)
    (global-hl-line-mode 1)
    (hl-line-tests-update)
    (hl-line-unhighlight)
    (should (equal (hl-line-tests-highlight first) '(hl-line t -50)))
    (setq hl-line-sticky-flag nil)
    (hl-line-mode 1)
    (should (equal (hl-line-tests-highlight first) '(hl-line nil -50)))
    (hl-line-unhighlight)
    (should-not (hl-line-tests-highlight first))
    (hl-line-mode -1)
    (should (equal (hl-line-tests-highlight first) '(hl-line t -50)))
    ;; This turns both modes off in the buffer.
    (hl-line-mode 'toggle)
    (should-not (hl-line-tests-highlight first))))

(provide 'hl-line-tests)

;;; hl-line-tests.el ends here
