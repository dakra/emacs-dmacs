;;; url-http-tests.el --- Test suite for url-http.  -*- lexical-binding: t -*-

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
(require 'url)

(ert-deftest url-http-tests-refused-connection ()
  "Check that a callback that kills its buffer is called once."
  (skip-unless (featurep 'make-network-process '(:server t)))
  (let* ((server (make-network-process :name "server" :server t
                                       :host "127.0.0.1" :service t))
         (port (process-contact server :service))
         (url-proxy-services nil)
         (calls 0))
    (delete-process server)
    (url-retrieve (format "http://127.0.0.1:%d/" port)
                  (lambda (_status)
                    (incf calls)
                    (kill-buffer))
                  nil t)
    (with-timeout (10 (ert-fail "Test timed out"))
      (while (= calls 0)
        (accept-process-output nil 0.1)))
    (should (= calls 1))))

(provide 'url-http-tests)

;;; url-http-tests.el ends here
