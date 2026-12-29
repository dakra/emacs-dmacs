;;; ns-win-tests.el --- tests for notifications on macOS  -*- lexical-binding: t -*-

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

(declare-function ns-notifications-notify "nsnotify.m")
(declare-function ns-notifications-close "nsnotify.m")
(declare-function ns-notifications--call "ns-win")
(declare-function ns-notifications-show-buffer "ns-win")

(ert-deftest ns-win-tests-arguments ()
  (skip-unless (fboundp 'ns-notifications-notify))
  (dolist (args '((:title 1) (:body x) (:replaces-id -1) (:reply t)
                  (:image-path 1) (:actions "a") (:actions ("a"))
                  (:actions ("a" b))))
    (should-error (apply #'ns-notifications-notify args)
                  :type 'wrong-type-argument))
  (should-error (ns-notifications-notify :title))
  (should-error (ns-notifications-close "1") :type 'wrong-type-argument))

(ert-deftest ns-win-tests-batch ()
  "Without the window system, there are no notifications."
  (skip-unless (and noninteractive (fboundp 'ns-notifications-notify)))
  (should-error (ns-notifications-notify :title "Test"))
  (should-not (ns-notifications-close 1)))

(ert-deftest ns-win-tests-call ()
  (skip-unless (fboundp 'ns-notifications--call))
  (let (called)
    (ns-notifications--call (lambda (id arg) (setq called (list id arg)))
                            1 "default")
    (should (equal called '(1 "default"))))
  (with-temp-buffer
    (let ((buffer (current-buffer))
          (inhibit-message t)
          (debug-on-error nil))
      (ns-notifications--call
       (lambda (&rest _) (set-buffer (messages-buffer)) (error "Test")) 1 "")
      (should (eq (current-buffer) buffer)))))

(ert-deftest ns-win-tests-show-buffer ()
  (skip-unless (fboundp 'ns-notifications-show-buffer))
  (save-window-excursion
    (delete-other-windows)
    (switch-to-buffer (messages-buffer))
    (let* ((window-min-height 1)
           (buffer (generate-new-buffer "ns-win-tests"))
           (show (with-current-buffer buffer (ns-notifications-show-buffer))))
      (funcall show 1 "default")
      (should (eq (window-buffer) buffer))
      (delete-other-windows)
      (let ((window (selected-window)))
        (select-window (split-window))
        (switch-to-buffer (messages-buffer))
        (funcall show 1 "default")
        (should (eq (selected-window) window)))
      (kill-buffer buffer)
      (let ((window (selected-window)))
        (funcall show 1 "default")
        (should (eq (selected-window) window))))))

;;; ns-win-tests.el ends here
