;;; query-replace-live.el --- One prompt with preview for query-replace  -*- lexical-binding: t; -*-

;; Copyright (C) 2026 Free Software Foundation, Inc.

;; Keywords: matching, convenience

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

;; This is the prompt of `query-replace' and the commands like it if
;; `query-replace-live' is non-nil.  It reads the text to replace and the
;; replacement in one minibuffer, separated by an arrow, and shows in the
;; buffer what will be replaced.  `perform-replace' does the replacement.
;;
;; The design follows the package visual-replace by Stephane Zermatten.

;;; Code:

(require 'multi-cursor)
(eval-when-compile
  (require 'cl-lib)
  (require 'subr-x))

(defface query-replace-live-selected
  '((t :inherit query-replace :inverse-video t))
  "Face for the match selected in the prompt of `query-replace'."
  :group 'matching
  :version "32.1")

;;; Keys

(defvar-keymap query-replace-live-switch-map
  :doc "Keys that change how `query-replace' searches and replaces.
In the prompt, they follow \\`M-s' or the key that opened the prompt."
  "r" '("regexp" . query-replace-live-toggle-regexp)
  "p" '("PCRE" . query-replace-live-toggle-pcre)
  "w" '("words" . query-replace-live-toggle-word)
  "c" '("case" . query-replace-live-toggle-case-fold)
  "l" '("lax whitespace" . query-replace-live-toggle-lax-whitespace)
  "d" '("direction" . query-replace-live-toggle-backward)
  "q" '("query" . query-replace-live-toggle-query)
  "SPC" '("whole buffer" . query-replace-live-toggle-buffer)
  "a" '("query from this match" . query-replace-live-query-from-match)
  "m" '("cursors at all matches" . query-replace-live-mark-all))

(defvar-keymap query-replace-live-map
  :doc "Keymap for the prompt of `query-replace'."
  :parent (make-composed-keymap
           (define-keymap "M-s" query-replace-live-switch-map)
           query-replace-read-map)
  "TAB" #'query-replace-live-other-field
  "C-s" #'query-replace-live-next-match
  "C-r" #'query-replace-live-previous-match
  "<remap> <exit-minibuffer>" #'query-replace-live-exit
  "<remap> <kill-line>" #'query-replace-live-kill-line
  "<remap> <move-beginning-of-line>" #'query-replace-live-beginning-of-line
  "<remap> <move-end-of-line>" #'query-replace-live-end-of-line
  "<remap> <previous-history-element>"
  #'query-replace-live-previous-history-element
  "<remap> <next-history-element>"
  #'query-replace-live-next-history-element
  "<remap> <previous-line-or-history-element>"
  #'query-replace-live-previous-line-or-history-element
  "<remap> <next-line-or-history-element>"
  #'query-replace-live-next-line-or-history-element)

(defvar quail-guidance-use-overlay)
(defvar savehist-minibuffer-history-variables)

;;; State of the prompt

(defvar query-replace-live--settings nil
  "Property list that says how to search and replace.
`:regexp' is nil, t or `pcre'.  `:word' is a DELIMITED-FLAG as for
`perform-replace'.  `:backward', `:query', `:buffer' and `:cursors' are
flags.  `:case-fold' and `:lax-whitespace' are only there if the user has
chosen a value.")

(defconst query-replace-live--saved-settings
  '(:regexp :word :case-fold :lax-whitespace)
  "Settings that the history keeps for each text to replace.")

(defvar query-replace-live--changed nil
  "Property list with the settings that the user has changed in this prompt.")

(defvar query-replace-live--typed nil
  "Settings for text that is not from the history.")

(defvar query-replace-live--switches nil
  "The argument SWITCHES of `query-replace-read-args'.")

(defvar query-replace-live--prompt nil
  "The argument PROMPT of `query-replace-read-args'.")

(defvar query-replace-live--default nil
  "What an empty input stands for.
It is a string to replace, or a pair (FROM . TO).")

(defvar query-replace-live--buffer nil
  "The buffer to replace in.")

(defvar query-replace-live--window nil
  "The window in which to show the matches.")

(defvar query-replace-live--highlight nil
  "Non-nil means show the matches.")

(defvar query-replace-live--origin nil
  "Point before the prompt.")

(defvar query-replace-live--region nil
  "The bounds of the active region, or nil.")

(defvar query-replace-live--selected nil
  "The match that the user moved to, or nil.
It is a list (FROM SETTINGS (BEG . END)).")

(defvar query-replace-live--start nil
  "Where to start replacing, or nil for the first match.")

(defvar query-replace-live--main-cursor nil
  "End of the match for the main cursor, or nil for the match at point.")

(defvar query-replace-live--moved nil
  "Non-nil if the window shows another part of the buffer than before.")

(defvar query-replace-live--window-start nil
  "Start of the window before the prompt.")

(defvar query-replace-live--shown nil
  "What the overlays in the buffer were made for.")

(defvar query-replace-live--counted nil
  "What the matches were counted for.")

(defvar query-replace-live--overlays nil
  "Overlays in the buffer.")

(defvar query-replace-live--timer nil
  "Timer that shows the matches.")

(defvar-local query-replace-live--prompt-overlay nil)
(defvar-local query-replace-live--count-overlay nil)
(defvar-local query-replace-live--error-overlay nil)
(defvar-local query-replace-live--history-position 0)
(defvar-local query-replace-live--to-history nil
  "Position in the history of replacements and the text typed before.
It is nil if the replacement came from the history together with the
text to replace.")

(defun query-replace-live--get (setting)
  "Return the value of SETTING."
  (plist-get query-replace-live--settings setting))

;;; Input

(defun query-replace-live--separator ()
  "Return the string to insert between the two fields."
  (propertize " "
              'display (or (query-replace--separator) " -> ")
              'face 'minibuffer-prompt
              'separator t))

(defun query-replace-live--separator-start ()
  "Return the start of the separator in the minibuffer, or nil."
  (text-property-any (minibuffer-prompt-end) (point-max) 'separator t))

(defun query-replace-live--separator-end ()
  "Return the end of the separator in the minibuffer, or nil."
  (when-let* ((start (query-replace-live--separator-start)))
    (or (text-property-not-all start (point-max) 'separator t)
        (point-max))))

(defun query-replace-live--in-replacement-p ()
  "Return non-nil if point is in the replacement."
  (when-let* ((end (query-replace-live--separator-end)))
    (>= (point) end)))

(defun query-replace-live--split (text)
  "Return a pair (FROM . TO) for the minibuffer contents TEXT.
TO is nil if there is no separator."
  (let ((split (query-replace--split-string text)))
    (cons (search--set-pcre
           (substring-no-properties (if (consp split) (car split) split))
           (eq 'pcre (query-replace-live--get :regexp)))
          (and (consp split) (cdr split)))))

(defun query-replace-live--error (from)
  "Return a message if FROM is an invalid regexp, else nil."
  (and (query-replace-live--get :regexp)
       (not (query-replace-live--get :word))
       (condition-case err
           (progn (string-match-p from "") nil)
         (invalid-regexp (cadr err)))))

;;; Search

(defmacro query-replace-live--with-window (&rest body)
  "Evaluate BODY in the window with the matches, with the current settings."
  (declare (indent 0) (debug t))
  `(with-selected-window query-replace-live--window
     (query-replace--call-with-settings query-replace-live--settings
                                        (lambda () ,@body))))

(defun query-replace-live--bounds ()
  "Return the parts of the buffer to replace in, as a list of (BEG . END)."
  (cond
   ((query-replace-live--get :buffer) (list (cons (point-min) (point-max))))
   (query-replace-live--region)
   ((query-replace-live--get :backward)
    (list (cons (point-min) query-replace-live--origin)))
   (t (list (cons query-replace-live--origin (point-max))))))

(defun query-replace-live--range ()
  "Return (BEG . END) around all parts of the buffer to replace in."
  (let ((bounds (query-replace-live--bounds)))
    (cons (apply #'min (mapcar #'car bounds))
          (apply #'max (mapcar #'cdr bounds)))))

(defun query-replace-live--case-fold (from)
  "Return non-nil if a search for FROM ignores case."
  (if (and case-fold-search search-upper-case)
      (isearch-no-upper-case-p from (query-replace-live--get :regexp))
    case-fold-search))

(defun query-replace-live--map-matches (function from beg end &optional backward)
  "Call FUNCTION for the matches of FROM between BEG and END.
These are the matches that `perform-replace' finds between BEG and END,
starting at END if BACKWARD.  FUNCTION gets the number of matches before
as its argument, and the match data says where the match is.  Stop when
FUNCTION returns non-nil, and return that value."
  (let* ((regexp (and (query-replace-live--get :regexp) t))
         (word (query-replace-live--get :word))
         (case-fold-search (query-replace-live--case-fold from))
         (limit (if backward beg end))
         (step (if backward -1 1))
         (left (lambda () (* step (- limit (point)))))
         (bounds (query-replace-live--bounds))
         ;; Like `perform-replace', only look at this if there are several.
         (in-bounds-p (if (cdr bounds)
                          (replace--region-filter bounds)
                        #'always))
         ;; Do not open what is folded.
         (search-invisible (if (eq search-invisible 'open)
                               'can-be-opened
                             search-invisible))
         (again t)
         (count 0)
         value match)
    (save-excursion
      (goto-char (if backward end beg))
      (while (and (not value)
                  (> (funcall left) 0)
                  (setq match
                        (cond
                         ((consp again) again)
                         ((or again
                              (and (> (funcall left) 1)
                                   (progn (forward-char step) t)))
                          (and (replace-search from limit regexp word
                                               case-fold-search backward)
                               (match-data t))))))
        (goto-char (nth (if backward 0 1) match))
        ;; An empty match cannot be next to the match before it.
        (setq again
              (and (/= (nth 0 match) (nth 1 match))
                   (or (not regexp)
                       (and (if backward
                                ;; Without a limit, this can look at the
                                ;; whole buffer.
                                (looking-back from (- (point) 1000))
                              (looking-at from))
                            (/= (match-beginning 0) (match-end 0))
                            (match-data t)))))
        (set-match-data match)
        (when (and (funcall in-bounds-p (nth 0 match) (nth 1 match))
                   (not (and query-replace-skip-read-only
                             (text-property-not-all (nth 0 match) (nth 1 match)
                                                    'read-only nil)))
                   (save-match-data
                     (and (funcall isearch-filter-predicate
                                   (nth 0 match) (nth 1 match))
                          (or search-invisible
                              (not (isearch-range-invisible
                                    (nth 0 match) (nth 1 match)))))))
          (setq value (save-match-data (funcall function count))
                count (1+ count)))))
    value))

(defun query-replace-live--map-scope (function from)
  "Call FUNCTION for all matches of FROM that will be replaced.
See `query-replace-live--map-matches'."
  (let ((range (query-replace-live--range)))
    (query-replace-live--map-matches function from (car range) (cdr range)
                                     (query-replace-live--get :backward))))

(defun query-replace-live--selection (from)
  "Return the bounds of the selected match of FROM, or nil.
A match is no longer selected when something about the search changes."
  (pcase query-replace-live--selected
    (`(,(pred (equal from)) ,(pred (equal query-replace-live--settings)) ,match)
     match)))

(defun query-replace-live--replacer (from to)
  "Return a function that returns the replacement for the current match.
The match is one of FROM, and TO is the replacement text.  The function
takes the number of matches before as its argument.  Return nil if there
is nothing to preview."
  (when-let* ((to)
              (compiled (query-replace-compile-replacement
                         to (query-replace-live--get :regexp)))
              ;; Do not run what the user has not confirmed yet.
              ((or (stringp compiled) (not (unsafep (cdr compiled))))))
    (let ((nocasify (not (and case-replace
                              (query-replace-live--case-fold from))))
          (literal (not (query-replace-live--get :regexp))))
      (lambda (count)
        (match-substitute-replacement
         (if (stringp compiled)
             compiled
           (save-match-data
             ;; `unsafep' accepts functions like `file-exists-p', which can
             ;; open a connection for a remote file name.
             (let ((file-name-handler-alist nil))
               (funcall (car compiled) (cdr compiled) count))))
         nocasify literal)))))

(defun query-replace-live--hidden-p (beg end)
  "Return non-nil if nothing at the match from BEG to END is visible.
A string at the start of invisible text is."
  (and (> beg (point-min))
       (invisible-p (1- beg))
       (invisible-p beg)
       (or (= beg end)
           (= end (next-single-char-property-change beg 'invisible nil end)))))

(defun query-replace-live--visible-matches (from to)
  "Return the matches of FROM in the window as a list of (DATA . REPLACEMENT).
Of the matches in invisible text, only the first one can be among them.
DATA is the match data.  REPLACEMENT is what TO stands for there, or nil
if there is no preview."
  (let* ((replacer (ignore-errors (query-replace-live--replacer from to)))
         (start (window-start))
         (end (window-end nil t))
         (backward (query-replace-live--get :backward))
         (range (query-replace-live--range))
         (first (car range))
         (last (cdr range))
         ;; The number of a match depends on all matches before it.
         (counting (and replacer (query-replace-live--get :regexp)
                        (string-match-p "\\\\[,#]" to)))
         (deadline (time-add nil 0.1))
         matches)
    ;; Look a bit further than the window, because a match depends on where
    ;; the one before it ends.
    (when (or backward (not counting))
      (setq first (max first (save-excursion
                               (goto-char (- start 1000))
                               (pos-bol)))))
    (unless (and backward counting)
      ;; A long match can end far below the window.
      (setq last (min last (+ end (if backward 1000 100000)))))
    (if (eq 'late
            (query-replace-live--map-matches
             (lambda (count)
               (cond
                ((if backward
                     (< (match-end 0) start)
                   (> (match-beginning 0) end)))
                ((and (>= (match-end 0) start) (<= (match-beginning 0) end))
                 ;; A large folded text can have very many matches.  One
                 ;; of them says that there are matches here.
                 (unless (and matches
                              (query-replace-live--hidden-p
                               (match-beginning 0) (match-end 0)))
                   (push (cons (match-data t)
                               (and replacer
                                    (ignore-errors (funcall replacer count))))
                         matches))
                 nil)
                ((and counting (time-less-p deadline nil))
                 'late)))
             from first last backward))
        (query-replace-live--visible-matches from nil)
      (nreverse matches))))

(defun query-replace-live--neighbor (from position next)
  "Return the bounds of the first match of FROM after POSITION, or nil.
If NEXT is nil, it is the last match before POSITION."
  (let ((forward (eq next (not (query-replace-live--get :backward))))
        found)
    (query-replace-live--map-scope
     (lambda (_)
       (let ((beyond (if next
                         (> (match-beginning 0) position)
                       (< (match-beginning 0) position))))
         (when beyond
           (setq found (cons (match-beginning 0) (match-end 0))))
         (if forward beyond (not beyond))))
     from)
    found))

;;; Display in the buffer

(defun query-replace-live--group-faces ()
  "Return the list of the faces `isearch-group-1', `isearch-group-2', etc."
  (when query-replace-highlight-submatches
    (let ((n 0) face faces)
      (while (facep (setq face (intern (format "isearch-group-%d"
                                               (cl-incf n)))))
        (push face faces))
      (nreverse faces))))

(defun query-replace-live--map-groups (function data)
  "Call FUNCTION with start, end and face of each group in match DATA."
  (when-let* ((faces (query-replace-live--group-faces)))
    (cl-loop for (beg end) on (cddr data) by #'cddr
             for n from 0
             when (and beg end (<= (nth 0 data) beg) (<= end (nth 1 data)))
             do (funcall function beg end (nth (mod n (length faces)) faces)))))

(defun query-replace-live--overlay (beg end &rest properties)
  "Make an overlay from BEG to END with PROPERTIES."
  (let ((overlay (make-overlay beg end)))
    ;; Input can interrupt this, so remember the overlay first.
    (push overlay query-replace-live--overlays)
    (overlay-put overlay 'window query-replace-live--window)
    (while properties
      (overlay-put overlay (pop properties) (pop properties)))))

(defun query-replace-live--preview (data replacement selected)
  "Return the string to show for the match DATA, or nil.
REPLACEMENT is its replacement.  SELECTED non-nil means that it is the
selected match."
  (let* ((beg (nth 0 data))
         (match (buffer-substring beg (nth 1 data))))
    (query-replace-live--map-groups
     (lambda (from to face)
       (put-text-property (- from beg) (- to beg)
                          'query-replace-live-face face match))
     data)
    (when-let* ((string (replace-preview--format match replacement)))
      (if selected
          (propertize string 'face 'query-replace-live-selected)
        ;; The groups go over the faces that the preview has set.
        (let ((pos 0) next)
          (while (< pos (length string))
            (setq next (next-single-property-change
                        pos 'query-replace-live-face string (length string)))
            (when-let* ((face (get-text-property
                               pos 'query-replace-live-face string)))
              (add-face-text-property pos next face nil string))
            (setq pos next)))
        string))))

(defun query-replace-live--clear ()
  "Remove the overlays from the buffer."
  (mapc #'delete-overlay query-replace-live--overlays)
  (setq query-replace-live--overlays nil))

(defun query-replace-live--show-matches (matches selection)
  "Show MATCHES, a list as `query-replace-live--visible-matches' returns it.
SELECTION is the bounds of the selected match, or nil."
  (query-replace-live--clear)
  (pcase-dolist (`(,data . ,replacement) matches)
    (let* ((beg (nth 0 data))
           (end (nth 1 data))
           (selected (equal selection (cons beg end)))
           (string
            (or (and replacement
                     (query-replace-live--preview data replacement selected))
                (and (= beg end)
                     (or selected query-replace-lazy-highlight)
                     ;; A thin bar.
                     (propertize " " 'face
                                 (list (if selected
                                           'query-replace-live-selected
                                         'lazy-highlight)
                                       '(:height 0.2)))))))
      (cond
       ((and string (= beg end))
        ;; An empty overlay displays nothing.
        (query-replace-live--overlay beg end 'before-string string))
       (string
        (query-replace-live--overlay beg end 'display string 'priority 1001))
       (selected
        (query-replace-live--overlay
         beg end 'priority 1001 'face 'query-replace-live-selected))
       (query-replace-lazy-highlight
        (query-replace-live--overlay beg end 'priority 1000 'face 'lazy-highlight)
        (query-replace-live--map-groups
         (lambda (from to face)
           (query-replace-live--overlay from to 'priority 1001 'face face))
         data))))))

(defun query-replace-live--show-position (position)
  "Make sure that the window shows POSITION."
  (unless (pos-visible-in-window-p position)
    (goto-char position)
    (setq query-replace-live--moved t)
    (recenter)))

(defun query-replace-live--restore-window ()
  "Show the part of the buffer that the window showed before the prompt."
  (when query-replace-live--moved
    (setq query-replace-live--moved nil)
    (set-window-point query-replace-live--window query-replace-live--origin)
    (set-window-start query-replace-live--window
                      query-replace-live--window-start t)))

(defun query-replace-live--update-matches (from to)
  "Show what replacing FROM with TO does.
Go to the first match if none is visible."
  (unless (equal from (car query-replace-live--shown))
    (query-replace-live--restore-window))
  (query-replace-live--with-window
    (let ((matches (query-replace-live--visible-matches from to))
          (selection (query-replace-live--selection from)))
      (unless (or matches selection
                  (not query-replace-live--switches))
        (when-let* ((position (query-replace-live--map-scope
                               (lambda (_) (match-beginning 0)) from)))
          (query-replace-live--show-position position)
          (setq matches (query-replace-live--visible-matches from to))))
      (query-replace-live--show-matches matches selection))))

;;; Display in the minibuffer

(defun query-replace-live--describe-search (settings)
  "Return how SETTINGS, a property list, say to search."
  (let ((regexp (plist-get settings :regexp))
        (word (plist-get settings :word)))
    (string-join
     (delq nil
           (list
            (pcase (plist-member settings :case-fold)
              (`(,_ nil . ,_) "case-sensitive")
              (`(,_ . ,_) "case-insensitive"))
            (unless (eq regexp 'pcre)   ; It has no effect there.
              (pcase (plist-member settings :lax-whitespace)
                (`(,_ nil . ,_) "strict-whitespace")
                (`(,_ . ,_) "lax-whitespace")))
            (when word
              (string-trim-right (or (and (symbolp word)
                                          (get word 'isearch-message-prefix))
                                     "word")))
            (when (plist-get settings :backward) "backward")
            (if regexp "regexp" "string")))
     " ")))

(defun query-replace-live--describe ()
  "Return the prompt for the current settings."
  (let ((search (query-replace-live--describe-search
                 query-replace-live--settings)))
    (format-prompt
     (concat
      (if (not query-replace-live--switches)
          query-replace-live--prompt
        (concat (if (query-replace-live--get :query)
                    (string-remove-suffix " string"
                                          (concat "Query replace " search))
                  (concat "Replace " search))
                (cond ((query-replace-live--get :buffer) " in buffer")
                      (query-replace-live--region " in region"))))
      (when (eq 'pcre (query-replace-live--get :regexp)) " (PCRE)"))
     (pcase query-replace-live--default
       (`(,from . ,to)
        (let ((default (query-replace-live--describe-search
                        (query-replace-live--default-settings))))
          (concat (unless (equal default search) (concat default " "))
                  (mapconcat #'text-char-description from)
                  (or (query-replace--separator) " -> ")
                  (mapconcat #'text-char-description to))))
       ((and default (pred stringp))
        (mapconcat #'text-char-description default))))))

(defun query-replace-live--show-settings ()
  "Show the current settings in the prompt."
  (let ((regexp (query-replace-live--get :regexp)))
    (overlay-put query-replace-live--prompt-overlay 'display
                 (propertize (query-replace-live--describe)
                             'face 'minibuffer-prompt))
    (setq read-regexp--syntax (pcase regexp
                                ('nil nil)
                                ('pcre 'pcre)
                                (_ 'emacs)))
    (setq minibuffer-default (query-replace-live--suggestions))
    ;; This mode looks at the prompt.
    (let ((minibuffer--regexp-prompt-regexp
           (if regexp "" regexp-unmatchable)))
      (minibuffer--regexp-setup)
      (when (and regexp minibuffer-regexp-mode)
        (minibuffer--regexp-propertize)))))

(defun query-replace-live--suggestions ()
  "Return the elements for \\`M-n'."
  (with-current-buffer query-replace-live--buffer
    (save-excursion
      (goto-char query-replace-live--origin)
      (delete-dups
       (delq nil
             (cons (and (stringp query-replace-live--default)
                        query-replace-live--default)
                   (if (query-replace-live--get :regexp)
                       (read-regexp-suggestions)
                     (query-replace-read-from-suggestions))))))))

(defun query-replace-live--show-error (message)
  "Show MESSAGE after the input, or nothing if it is nil."
  (let* ((start (query-replace-live--separator-start))
         ;; After a separator at the end, it would not count for the
         ;; height of the window.
         (position (if (eq (query-replace-live--separator-end) (point-max))
                       start
                     (point-max))))
    (when message
      (setq message (propertize (format " [%s]" message)
                                'face 'error))
      ;; Without this, the cursor would be after the message.
      (when (= (point) position)
        (put-text-property 0 1 'cursor 1 message)))
    (move-overlay query-replace-live--error-overlay position position)
    (overlay-put query-replace-live--error-overlay 'after-string message)))

(defun query-replace-live--update-count (from)
  "Show in the prompt how many matches of FROM will be replaced.
FROM is empty if there is nothing to count."
  (let ((key (list from query-replace-live--settings
                   (buffer-chars-modified-tick query-replace-live--buffer)))
        (count (and (not (equal from "")) 0)))
    (unless (or (not minibuffer-lazy-count-format)
                (equal key query-replace-live--counted))
      ;; Counting can take some time.
      (redisplay)
      (when (eq 'done
                (while-no-input
                  (when count
                    (condition-case nil
                        (query-replace-live--with-window
                          (query-replace-live--map-scope
                           (lambda (_) (ignore (cl-incf count))) from))
                      (error (setq count nil))))
                  'done))
        (setq query-replace-live--counted key)
        (overlay-put query-replace-live--count-overlay 'before-string
                     (and count
                          (propertize
                           (format minibuffer-lazy-count-format count)
                           'face 'minibuffer-prompt)))))))

(defun query-replace-live--set-fields ()
  "Make each side of the separator a field."
  (when-let* ((start (query-replace-live--separator-start))
              (end (query-replace-live--separator-end)))
    (with-silent-modifications
      (put-text-property (minibuffer-prompt-end) start 'field 'from)
      (remove-text-properties start end '(field nil))
      (put-text-property end (point-max) 'field 'to))))

(defun query-replace-live--update ()
  "Show what the text in the minibuffer does."
  ;; Another minibuffer can be open when the timer runs.
  (when query-replace-live--prompt-overlay
    (pcase-let* ((`(,from . ,to) (query-replace-live--split
                                  (minibuffer-contents)))
                 (message (query-replace-live--error from))
                 (from (if message "" from))
                 (window query-replace-live--window))
      (query-replace-live--show-error message)
      (when (and query-replace-live--highlight
                 (window-live-p window)
                 (eq (window-buffer window) query-replace-live--buffer))
        (let ((key (list from to query-replace-live--settings
                         query-replace-live--selected
                         (window-start window) (window-end window)
                         (buffer-chars-modified-tick
                          query-replace-live--buffer))))
          (cond
           ((equal from "")
            (query-replace-live--clear)
            (query-replace-live--restore-window)
            (setq query-replace-live--shown nil))
           ((not (equal key query-replace-live--shown))
            (unless (eq t (while-no-input
                            (ignore-errors
                              (query-replace-live--update-matches from to))
                            nil))
              (setq query-replace-live--shown key)))))
        (query-replace-live--update-count from)))))

;;; Settings

(defun query-replace-live--set (&rest settings)
  "Change SETTINGS, a property list, as the user asked for."
  (unless query-replace-live--switches
    (user-error "This command does not let you change that"))
  (query-replace-live--change settings))

(defun query-replace-live--change (settings)
  "Change SETTINGS, a property list."
  (let ((new (copy-sequence query-replace-live--settings)))
    (cl-loop for (key value) on settings by #'cddr
             do (setq new (plist-put new key value)
                      query-replace-live--changed
                      (plist-put query-replace-live--changed key value)))
    (setq query-replace-live--settings new
          query-replace-live--typed new))
  (query-replace-live--show-settings))

(defun query-replace-live-toggle-regexp ()
  "Toggle whether to replace matches of a regexp."
  (interactive nil minibuffer-mode)
  (if (query-replace-live--get :regexp)
      (query-replace-live--set :regexp nil)
    (query-replace-live--set :regexp (if (search-pcre-p) 'pcre t) :word nil)))

(defun query-replace-live-toggle-pcre ()
  "Toggle between PCRE and Emacs syntax for the regexp to replace.
If the text to replace is not a regexp, make it one in PCRE syntax."
  (interactive nil minibuffer-mode)
  (unless (pcre-available-p)
    (user-error "This Emacs was built without PCRE2"))
  (let ((regexp (query-replace-live--get :regexp)))
    (when (or read-regexp-inhibit-pcre
              (not (or regexp query-replace-live--switches)))
      (user-error "This command does not accept PCRE regexps"))
    (query-replace-live--change
     (list :regexp (if (eq regexp 'pcre) t 'pcre) :word nil))))

(defun query-replace-live-toggle-word ()
  "Toggle whether to replace only whole words."
  (interactive nil minibuffer-mode)
  (if (query-replace-live--get :word)
      (query-replace-live--set :word nil)
    (query-replace-live--set :word t :regexp nil)))

(defun query-replace-live-toggle-case-fold ()
  "Toggle whether to ignore case."
  (interactive nil minibuffer-mode)
  (let ((from (car (query-replace-live--split (minibuffer-contents)))))
    (query-replace-live--set
     :case-fold (not (query-replace-live--with-window
                       (query-replace-live--case-fold from))))))

(defun query-replace-live-toggle-lax-whitespace ()
  "Toggle whether a space matches any whitespace."
  (interactive nil minibuffer-mode)
  (when (eq 'pcre (query-replace-live--get :regexp))
    (user-error "A space in a PCRE regexp only matches a space"))
  (query-replace-live--set
   :lax-whitespace (not (query-replace-live--with-window
                          (if (query-replace-live--get :regexp)
                              replace-regexp-lax-whitespace
                            replace-lax-whitespace)))))

(defun query-replace-live-toggle-backward ()
  "Toggle the direction of the replacement."
  (interactive nil minibuffer-mode)
  (query-replace-live--set :backward (not (query-replace-live--get :backward))))

(defun query-replace-live-toggle-query ()
  "Toggle whether to ask about each match."
  (interactive nil minibuffer-mode)
  (query-replace-live--set :query (not (query-replace-live--get :query))))

(defun query-replace-live-toggle-buffer ()
  "Toggle whether to replace in the whole buffer."
  (interactive nil minibuffer-mode)
  (query-replace-live--set :buffer (not (query-replace-live--get :buffer))))

;;; History

(defun query-replace-live--restore-typed ()
  "Go back to the settings that the user has chosen."
  (unless (equal query-replace-live--settings query-replace-live--typed)
    (setq query-replace-live--settings query-replace-live--typed)
    (query-replace-live--show-settings)))

(defun query-replace-live--settings-for (from)
  "Return the settings to use for FROM, an element of the history.
These are the ones that it was used with before, unless the user has
asked for a word search or the settings cannot be changed."
  (let ((saved (get-text-property 0 'query-replace-live from))
        (typed query-replace-live--typed))
    (cond
     ;; The last text that Isearch has searched for.
     ((get-text-property 0 'isearch-regexp-function from)
      (setq typed (plist-put (copy-sequence typed) :word
                             (get-text-property 0 'isearch-regexp-function
                                                from)))
      (if query-replace-live--switches
          (plist-put typed :regexp nil)
        typed))
     ((and saved query-replace-live--switches (not (plist-get typed :word)))
      (append saved
              (cl-loop for (key value) on typed by #'cddr
                       unless (memq key query-replace-live--saved-settings)
                       append (list key value))))
     ((and (plist-get typed :regexp) (not (read-regexp--any-syntax-p from)))
      (plist-put (copy-sequence typed)
                 :regexp (if (and (pcre-regexp-p from)
                                  (not read-regexp-inhibit-pcre))
                             'pcre
                           t)))
     (t typed))))

(defun query-replace-live--default-settings ()
  "Return the settings to use for the default.
These are the ones that it was used with before, with what the user has
changed in this prompt.  A regexp keeps its syntax."
  (let ((saved (query-replace-live--settings-for
                (car (ensure-list query-replace-live--default)))))
    (append (when (and (plist-get saved :regexp)
                       (plist-get query-replace-live--changed :regexp))
              (list :regexp (plist-get saved :regexp)))
            query-replace-live--changed
            saved)))

(defun query-replace-live--adopt (from)
  "Search in the way that was used for FROM, an element of the history."
  (setq query-replace-live--settings (query-replace-live--settings-for from))
  (query-replace-live--show-settings))

(defun query-replace-live--follow-history ()
  "Change the settings if the text in the minibuffer is from the history.
If there is no text to replace, go back to the settings for new text."
  (cond
   ((not (eql minibuffer-history-position
              query-replace-live--history-position))
    (setq query-replace-live--history-position minibuffer-history-position
          query-replace-live--to-history nil)
    (if (eql minibuffer-history-position 0)
        (progn
          (setq query-replace-live--to-history (list 0))
          (query-replace-live--restore-typed))
      (query-replace-live--adopt
       (buffer-substring (minibuffer-prompt-end)
                         (or (query-replace-live--separator-start)
                             (point-max))))))
   ((= (minibuffer-prompt-end)
       (or (query-replace-live--separator-start) (point-max)))
    (query-replace-live--restore-typed))))

(defun query-replace-live--replacement-history (n)
  "Insert the Nth previous replacement from the history."
  (pcase-let* ((start (query-replace-live--separator-end))
               (`(,position . ,typed) query-replace-live--to-history)
               (history (symbol-value query-replace-to-history-variable))
               (new (+ position n)))
    (cond
     ((> new (length history))
      (user-error "Beginning of history; no preceding item"))
     ((< new -1)
      (user-error "End of defaults; no next item")))
    (when (eql position 0)
      (setq typed (buffer-substring-no-properties start (point-max))))
    (delete-region start (point-max))
    (goto-char (point-max))
    (insert (substring-no-properties
             (pcase new
               (-1 (car (query-replace-live--split (minibuffer-contents))))
               (0 typed)
               (_ (nth (1- new) history)))))
    (setq query-replace-live--to-history (cons new typed))))

(defun query-replace-live-previous-history-element (n)
  "Insert the previous element of the history, or the Nth previous one.
In a new replacement, it is a previous replacement."
  (interactive "p" minibuffer-mode)
  (if (query-replace-live--in-new-replacement-p)
      (query-replace-live--replacement-history n)
    (previous-history-element n)))

(defun query-replace-live-next-history-element (n)
  "Insert the next element of the history, or the Nth next one.
In a new replacement, it is a later replacement, or the text to replace."
  (interactive "p" minibuffer-mode)
  (if (query-replace-live--in-new-replacement-p)
      (query-replace-live--replacement-history (- n))
    (next-history-element n)))

(defun query-replace-live--in-new-replacement-p ()
  "Return non-nil if point is in a replacement not from the history."
  (and query-replace-live--to-history
       (query-replace-live--in-replacement-p)))

(defun query-replace-live--one-line-replacement-p ()
  "Return non-nil if point is in a new replacement without newlines."
  (and (query-replace-live--in-new-replacement-p)
       (not (save-excursion
              (goto-char (query-replace-live--separator-end))
              (search-forward "\n" nil t)))))

(defun query-replace-live-previous-line-or-history-element (n)
  "Move up N lines, or insert the Nth previous element of the history."
  (interactive "^p" minibuffer-mode)
  (if (query-replace-live--one-line-replacement-p)
      (query-replace-live--replacement-history n)
    (previous-line-or-history-element n)))

(defun query-replace-live-next-line-or-history-element (n)
  "Move down N lines, or insert the Nth next element of the history."
  (interactive "^p" minibuffer-mode)
  (if (query-replace-live--one-line-replacement-p)
      (query-replace-live--replacement-history (- n))
    (next-line-or-history-element n)))

;;; Other commands

(defun query-replace-live--goto-replacement ()
  "Move to the end of the replacement, after inserting the separator.
In an empty prompt, insert the default text to replace."
  (when-let* (((= (minibuffer-prompt-end) (point-max)))
              (default (car (ensure-list query-replace-live--default))))
    (insert default)
    (setq query-replace-live--settings (query-replace-live--default-settings))
    (query-replace-live--show-settings))
  (query-replace-live--add-to-history
   query-replace-from-history-variable
   (car (query-replace-live--split (minibuffer-contents))))
  (goto-char (point-max))
  (unless (query-replace-live--separator-start)
    (insert (query-replace-live--separator))
    (setq query-replace-live--to-history (list 0))))

(defun query-replace-live-other-field ()
  "Move between the text to replace and the replacement."
  (interactive nil minibuffer-mode)
  (if (query-replace-live--in-replacement-p)
      (goto-char (query-replace-live--separator-start))
    (query-replace-live--goto-replacement)))

(defun query-replace-live-exit ()
  "Move to the replacement, or replace if there is one.
In an empty prompt, accept the default."
  (interactive nil minibuffer-mode)
  (let ((from (car (query-replace-live--split (minibuffer-contents)))))
    (when (query-replace-live--error from)
      (user-error "Invalid regexp"))
    (when (and query-replace-live--default
               (equal from "")
               (query-replace-live--separator-end))
      (user-error "Nothing to replace")))
  (if (or (query-replace-live--in-replacement-p)
          (not (memq (query-replace-live--separator-end)
                     (list nil (point-max))))
          (and (= (minibuffer-prompt-end) (point-max))
               (consp query-replace-live--default)))
      (exit-minibuffer)
    (query-replace-live--goto-replacement)))

(defun query-replace-live-query-from-match ()
  "Replace, starting at the selected match and asking about each one.
Select a match with \\<query-replace-live-map>\
\\[query-replace-live-next-match] and \\[query-replace-live-previous-match]."
  (interactive nil minibuffer-mode)
  (unless (query-replace-live--separator-start)
    (user-error "There is no replacement yet"))
  (let ((match (query-replace-live--selection
                (car (query-replace-live--split (minibuffer-contents))))))
    (when (and match (cdr (query-replace-live--bounds)))
      (user-error "Cannot start inside a region with several parts"))
    (query-replace-live--set :query t)
    (setq query-replace-live--start
          (if (query-replace-live--get :backward) (cdr match) (car match))))
  (goto-char (point-max))
  (query-replace-live-exit))

(defun query-replace-live-mark-all ()
  "Put a cursor at each match instead of replacing, see `multi-cursor-mode'.
The matches become the regions of the cursors.  The main cursor goes to
the match selected with \\<query-replace-live-map>\
\\[query-replace-live-next-match] or \\[query-replace-live-previous-match],
or else to the one at point or the next one."
  (interactive nil minibuffer-mode)
  (let ((from (car (query-replace-live--split (minibuffer-contents)))))
    (when (or (equal from "") (query-replace-live--error from))
      (user-error "Nothing to search for"))
    ;; Changing a setting deselects the match.
    (let ((match (query-replace-live--selection from)))
      (query-replace-live--set :cursors t)
      (setq query-replace-live--main-cursor (cdr match))))
  (exit-minibuffer))

(defun query-replace-live--select (next)
  "Select the next match if NEXT is non-nil, else the previous one."
  (unless query-replace-live--highlight
    (user-error "This command does not show matches"))
  (let ((from (car (query-replace-live--split (minibuffer-contents)))))
    (when (or (equal from "") (query-replace-live--error from))
      (user-error "Nothing to search for"))
    (query-replace-live--with-window
      (let* ((selected (query-replace-live--selection from))
             (position (cond (selected (car selected))
                             (next (1- query-replace-live--origin))
                             (t query-replace-live--origin)))
             (match (or (query-replace-live--neighbor from position next)
                        ;; Point can be at the end of the region.
                        (and (not selected)
                             (query-replace-live--map-scope
                              (lambda (_)
                                (cons (match-beginning 0) (match-end 0)))
                              from)))))
        (unless match
          (user-error "No %s match" (if next "next" "previous")))
        (setq query-replace-live--selected
              (list from query-replace-live--settings match))
        ;; This opens a fold, depending on `search-invisible'.
        (isearch-range-invisible (car match) (cdr match))
        (query-replace-live--show-position (car match))))))

(defun query-replace-live-next-match ()
  "Select the next match, or the first one after point.
Only the matches that will be replaced count."
  (interactive nil minibuffer-mode)
  (query-replace-live--select t))

(defun query-replace-live-previous-match ()
  "Select the previous match, or the last one before point.
Only the matches that will be replaced count."
  (interactive nil minibuffer-mode)
  (query-replace-live--select nil))

(defun query-replace-live-beginning-of-line ()
  "Move to the beginning of the line, or of the replacement."
  (interactive "^" minibuffer-mode)
  (goto-char (max (pos-bol)
                  (if (query-replace-live--in-replacement-p)
                      (query-replace-live--separator-end)
                    (minibuffer-prompt-end)))))

(defun query-replace-live-end-of-line ()
  "Move to the end of the line, or of the text to replace."
  (interactive "^" minibuffer-mode)
  (goto-char (min (pos-eol)
                  (if (query-replace-live--in-replacement-p)
                      (point-max)
                    (or (query-replace-live--separator-start) (point-max))))))

(defun query-replace-live-kill-line (&optional arg)
  "Kill the rest of the line, or of the text to replace.
ARG is as for `kill-line'."
  (interactive "P" minibuffer-mode)
  (let ((start (query-replace-live--separator-start)))
    (if (or arg (not start) (query-replace-live--in-replacement-p))
        (kill-line arg)
      (kill-region (point) start))))

;;; Entry point

(defun query-replace-live--define-opening-key ()
  "Make the key that opened this prompt a prefix for the switches."
  (let ((keys (this-single-command-keys)))
    (when (and (length> keys 0)
               (seq-every-p #'atom keys)
               (not (memq (aref keys 0) '(menu-bar tool-bar tab-bar)))
               ;; Do not take a key that is needed here.
               (memq (key-binding keys)
                     (list nil this-command
                           'query-replace 'query-replace-regexp))
               (not (seq-some (lambda (n)
                                (commandp (key-binding (seq-take keys n))))
                              (number-sequence 1 (1- (length keys))))))
      (local-set-key keys query-replace-live-switch-map))))

(defun query-replace-live--setup ()
  "Set up the minibuffer."
  (setq-local text-property-default-nonsticky
              (append '((separator . t) (face . t))
                      text-property-default-nonsticky)
              query-replace-live--prompt-overlay
              (make-overlay (point-min) (minibuffer-prompt-end))
              query-replace-live--count-overlay
              (make-overlay (point-min) (point-min) nil t)
              query-replace-live--error-overlay
              (make-overlay (point-max) (point-max) nil t t)
              query-replace-live--history-position 0
              query-replace-live--to-history (list 0)
              ;; Blinking would delay the preview.
              blink-matching-paren nil)
  (query-replace-live--define-opening-key)
  (query-replace-live--show-settings)
  (add-hook 'post-command-hook #'query-replace-live--post-command nil t)
  (query-replace-live--post-command))

(defun query-replace-live--post-command ()
  "Update the prompt and the matches after a command."
  (query-replace-live--follow-history)
  (query-replace-live--set-fields)
  (unless executing-kbd-macro
    (query-replace-live--cancel-timer)
    ;; Show what was typed first, because a search can take some time.
    (setq query-replace-live--timer
          (run-with-idle-timer 0 nil #'query-replace-live--update))))

(defun query-replace-live--cancel-timer ()
  "Cancel the timer that shows the matches."
  (when query-replace-live--timer
    (cancel-timer query-replace-live--timer)
    (setq query-replace-live--timer nil)))

(defun query-replace-live--read (initial history)
  "Read a pair (FROM . TO) in the minibuffer.
INITIAL is the text to start with.  HISTORY is a list of strings."
  (let ((map (make-sparse-keymap))
        (minibuffer-history history)
        (minibuffer-allow-text-properties t)
        (history-add-new-input nil)
        (read-regexp--syntax nil)
        ;; Keep the Quail guidance out of the minibuffer.
        (quail-guidance-use-overlay t)
        input)
    (set-keymap-parent map query-replace-live-map)
    (unwind-protect
        (while (progn
                 (setq input (query-replace-live--split
                              (minibuffer-with-setup-hook
                                  (:append #'query-replace-live--setup)
                                (read-from-minibuffer
                                 (query-replace-live--describe)
                                 initial map nil nil
                                 (query-replace-live--suggestions) t))))
                 (when (and (equal (car input) "")
                            (stringp query-replace-live--default))
                   (setcar input query-replace-live--default))
                 ;; Something else than our own keys ended the prompt.
                 (not (or (cdr input)
                          (query-replace-live--get :cursors)
                          (and (equal (car input) "")
                               (consp query-replace-live--default)))))
          (setq initial (concat (car input) (query-replace-live--separator))))
      (query-replace-live--cancel-timer)
      (query-replace-live--clear)
      (when (window-live-p query-replace-live--window)
        (query-replace-live--restore-window))
      (isearch-clean-overlays))
    input))

(defun query-replace-live--changes (regexp-flag)
  "Return the SETTINGS for `query-replace--perform'.
REGEXP-FLAG and `query-replace-live--switches' say what the command does
if the user changes nothing."
  (let ((regexp (and (query-replace-live--get :regexp) t))
        (query (query-replace-live--get :query)))
    (append
     (unless (eq regexp (and regexp-flag t)) (list :regexp regexp))
     (unless (eq query (eq query-replace-live--switches 'query))
       (list :query query))
     (cl-loop for key in '(:case-fold :lax-whitespace)
              for setting = (plist-member query-replace-live--settings key)
              when setting append (list key (cadr setting)))
     (cl-loop for key in '(:buffer :cursors)
              when (query-replace-live--get key) append (list key t)))))

(defun query-replace-live--move-to-start ()
  "Make the command start at `query-replace-live--start'.
Move point or the start of the region there."
  (push-mark nil t)
  (goto-char query-replace-live--start)
  (if (and query-replace-live--region (not (query-replace-live--get :buffer)))
      (set-mark (if (query-replace-live--get :backward)
                    (caar query-replace-live--region)
                  (cdar query-replace-live--region)))
    (deactivate-mark))
  (setq query-replace-live--settings
        (plist-put query-replace-live--settings :buffer nil)))

;;;###autoload
(defun query-replace-live-read-args (prompt regexp-flag no-highlight switches
                                            &optional initial)
  "Read the arguments of a command like `query-replace' in one prompt.
PROMPT, REGEXP-FLAG, NO-HIGHLIGHT, SWITCHES and the value are as for
`query-replace-read-args'.  If INITIAL is non-nil, it is a list
\(FROM DELIMITED BACKWARD) to start with, and only TO is missing."
  (let* ((defaults (if (and regexp-flag read-regexp-inhibit-pcre)
                       (seq-remove (lambda (pair)
                                     (pcre-regexp-p (car pair)))
                                   query-replace-defaults)
                     query-replace-defaults))
         (query-replace-live--buffer (current-buffer))
         (query-replace-live--window (selected-window))
         (query-replace-live--highlight
          (and (not no-highlight)
               (or query-replace-lazy-highlight query-replace-show-preview)
               (eq (window-buffer) (current-buffer))))
         (query-replace-live--origin (point-marker))
         (query-replace-live--window-start (window-start))
         (query-replace-live--region
          (and (use-region-p)
               (mapcar (lambda (bounds)
                         (cons (copy-marker (car bounds))
                               (copy-marker (cdr bounds))))
                       (funcall region-extract-function 'bounds))))
         (query-replace-live--prompt (string-remove-suffix ": " prompt))
         (query-replace-live--switches switches)
         (query-replace-live--default
          (cond
           (initial nil)
           ((if regexp-flag
                (and query-replace-read-from-regexp-default
                     (let ((default query-replace-read-from-regexp-default))
                       (car (ensure-list (if (functionp default)
                                             (funcall default)
                                           default)))))
              (and query-replace-read-from-default
                   (funcall query-replace-read-from-default))))
           (t (car defaults))))
         (query-replace-live--settings
          (list :regexp
                (and regexp-flag
                     (if (if initial
                             (pcre-regexp-p (car initial))
                           (and (search-pcre-p)
                                (not read-regexp-inhibit-pcre)))
                         'pcre
                       t))
                :word (if initial
                          (nth 1 initial)
                        (and current-prefix-arg
                             (not (eq current-prefix-arg '-))))
                :backward (if initial
                              (nth 2 initial)
                            (eq current-prefix-arg '-))
                :query (eq switches 'query)
                ;; Other commands do not start at point.
                :buffer (or (not switches)
                            (and query-replace-whole-buffer
                                 (not query-replace-live--region)))))
         (query-replace-live--typed query-replace-live--settings)
         (query-replace-live--changed nil)
         (query-replace-live--selected nil)
         (query-replace-live--start nil)
         (query-replace-live--moved nil)
         (query-replace-live--shown nil)
         (query-replace-live--counted nil)
         (query-replace-live--overlays nil)
         (query-replace-live--timer nil)
         (input (save-mark-and-excursion
                  (query-replace-live--read
                   (and initial
                        (concat (substring-no-properties (car initial))
                                (query-replace-live--separator)))
                   (append
                    (when query-replace-from-to-separator
                      (mapcar (lambda (pair)
                                (concat (query-replace-descr (car pair))
                                        (query-replace-live--separator)
                                        (query-replace-descr (cdr pair))))
                              defaults))
                    (symbol-value query-replace-from-history-variable))))))
    (when query-replace-live--start
      (query-replace-live--move-to-start))
    (cond
     ((query-replace-live--get :cursors)
      (query-replace-live--add-to-history query-replace-from-history-variable
                                          (car input))
      (setcdr input ""))
     ((cdr input)
      (query-replace-live--add-pair-to-history (car input) (cdr input)))
     (t
      (setq input (cons (query-replace-live--accept-default)
                        (cdr query-replace-live--default)))))
    (pcase-let ((`(,from . ,to) input)
                (regexp (query-replace-live--get :regexp)))
      (when regexp
        (query-replace--warn-escape from))
      (append (list from
                    (query-replace-compile-replacement to regexp)
                    (query-replace-live--get :word)
                    (query-replace-live--get :backward))
              (and switches
                   (list (query-replace-live--changes regexp-flag)))))))

(defun query-replace-live--accept-default ()
  "Use the settings of the default pair, and return its text to replace."
  (let ((from (car query-replace-live--default)))
    (setq query-replace-live--settings (query-replace-live--default-settings))
    (search--set-pcre (substring-no-properties from)
                      (eq 'pcre (query-replace-live--get :regexp)))))

(defun query-replace-live--add-to-history (variable string)
  "Add STRING to the history VARIABLE."
  (add-to-history variable string)
  ;; Savehist only sees the variable that the minibuffer uses.
  (when (bound-and-true-p savehist-mode)
    (add-to-list 'savehist-minibuffer-history-variables variable)))

(defun query-replace-live--add-pair-to-history (from to)
  "Add FROM and TO to the history, with the settings for the search."
  (query-replace-live--add-to-history query-replace-from-history-variable from)
  (query-replace-live--add-to-history query-replace-to-history-variable to)
  (add-to-history
   'query-replace-defaults
   (cons (propertize
          from 'query-replace-live
          (cl-loop for key in query-replace-live--saved-settings
                   for setting = (plist-member query-replace-live--settings key)
                   when setting append (list key (cadr setting))))
         to)
   nil t))

;;; Cursors at the matches

;;;###autoload
(defun query-replace-live--add-cursors (from regexp-flag delimited start end
                                             backward noncontiguous)
  "Put a cursor at each match of FROM, and make the match its region.
The main cursor goes to the first match that ends at or after point or
`query-replace-live--main-cursor'.  If there is none, it goes to the last
match.  The arguments are those of `perform-replace'."
  (let ((query-replace-live--settings
         (list :regexp regexp-flag :word delimited :backward backward))
        (query-replace-live--origin (point))
        (query-replace-live--region
         (cond (noncontiguous (funcall region-extract-function 'bounds))
               (start (list (cons start end)))))
        (position (or query-replace-live--main-cursor (point)))
        matches main)
    (setq query-replace-live--main-cursor nil)
    (query-replace-live--map-scope
     (lambda (_)
       (push (cons (match-beginning 0) (match-end 0)) matches)
       nil)
     from)
    (unless matches
      (user-error "No match"))
    (unless backward
      (setq matches (nreverse matches)))
    (setq main (or (seq-find (lambda (match) (>= (cdr match) position)) matches)
                   (car (last matches))))
    (when multi-cursor-mode
      (multi-cursor-mode -1))
    (unless (eql (mark t) (point))
      (push-mark nil t))
    (deactivate-mark)
    (goto-char (cdr main))
    (unless (= (car main) (cdr main))
      (push-mark (car main) t t))
    ;; If the match is in invisible text, point has to stay there for the
    ;; region to be the match.
    (setq disable-point-adjustment t)
    (pcase-dolist (`(,beg . ,end) matches)
      (multi-cursor-add end (and (/= beg end) beg)))
    (multi-cursor-update)))

;;; The position among the matches

;;;###autoload
(defun query-replace-live--count-rest (prompt from regexp-flag delimited
                                              backward match limit)
  "Return the number of matches of FROM that follow the one with data MATCH.
FROM, REGEXP-FLAG, DELIMITED and BACKWARD are arguments of
`perform-replace'.  Stop at LIMIT, or at the end of the buffer if that is
nil, or its beginning if BACKWARD.  Show PROMPT while counting.  Return nil
if that fails or the user types something, or if the prompt is not to show
the position of the match."
  (unless (or (not minibuffer-lazy-count-format)
              (not lazy-count-prefix-format)
              executing-kbd-macro
              ;; These can depend on how often they were called, like that
              ;; of `xref-query-replace-in-results'.
              replace-search-function
              replace-re-search-function)
    (let ((message-log-max nil))
      (message "%s" prompt))
    (redisplay)
    (let ((query-replace-live--settings
           (list :regexp regexp-flag :word delimited :buffer t))
          (start (nth (if backward 0 1) match))
          (limit (or limit (if backward (point-min) (point-max))))
          (count 0))
      (and (eq 'done
               (ignore-errors
                 (while-no-input
                   (query-replace-live--map-matches
                    (lambda (_)
                      ;; An empty match cannot be next to the last one.
                      (unless (= start (match-beginning 0) (match-end 0))
                        (cl-incf count))
                      nil)
                    from (min start limit) (max start limit) backward)
                   'done)))
           count))))

(provide 'query-replace-live)

;;; query-replace-live.el ends here
