;;; indent-guides.el --- minor mode for indent guides  -*- lexical-binding: t -*-

;; Copyright (C) 2026 Free Software Foundation, Inc.

;; Maintainer: emacs-devel@gnu.org
;; Keywords: convenience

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

;; Provides a minor mode for indent guides, vertical lines at the levels
;; of the indentation.  Redisplay draws them, see `indent-guides'.  This
;; file finds out how many columns a level has, and the scope of point
;; from the syntax tree of buffers that have one.

;;; Code:

(require 'treesit)
(treesit-declare-unavailable-functions)

(defvar c-basic-offset)

(defgroup indent-guides nil
  "Vertical lines at the levels of the indentation."
  :group 'convenience
  :group 'display)

(defcustom indent-guides-scope-nodes
  (let ((c '(function_definition struct_specifier union_specifier
             enum_specifier if_statement for_statement while_statement
             do_statement switch_statement))
        (js '(function_declaration generator_function_declaration
              function_expression generator_function arrow_function
              method_definition class_declaration class class_static_block
              if_statement for_statement for_in_statement while_statement
              do_statement switch_statement try_statement))
        (ts '(abstract_class_declaration interface_declaration
              enum_declaration type_alias_declaration)))
    `((bash function_definition if_statement for_statement
            c_style_for_statement while_statement case_statement)
      (c ,@c)
      (cpp class_specifier lambda_expression for_range_loop try_statement
           ,@c)
      (go function_declaration method_declaration func_literal struct_type
          interface_type if_statement for_statement
          expression_switch_statement type_switch_statement
          select_statement)
      (java class_declaration interface_declaration enum_declaration
            record_declaration annotation_type_declaration
            method_declaration constructor_declaration
            compact_constructor_declaration static_initializer
            lambda_expression if_statement for_statement
            enhanced_for_statement while_statement do_statement
            switch_expression synchronized_statement try_statement
            try_with_resources_statement)
      (javascript ,@js)
      (python function_definition class_definition for_statement if_statement
              with_statement while_statement try_statement match_statement)
      (rust trait_item impl_item macro_definition mod_item struct_item
            enum_item union_item function_item closure_expression
            if_expression for_expression while_expression loop_expression
            match_expression async_block unsafe_block)
      (tsx ,@ts ,@js)
      (typescript ,@ts ,@js)
      (yaml block_mapping_pair block_sequence_item)))
  "Syntax nodes that are the scope of point, for each tree-sitter language.
Each element has the form (LANGUAGE NODE-TYPE...).  The scope is the
innermost of these nodes around the line of point, or beginning on it, that
has at least `indent-guides-scope-lines' lines.  Guides outside of it have
the face `indent-guide-outside'.  In a language that is not in the list, or
without a NODE-TYPE, no guide has that face.

This takes effect when `indent-guides-mode' is turned on."
  :type '(alist :key-type (symbol :tag "Language")
                :value-type (repeat (symbol :tag "Node type")))
  :version "32.1")

(defcustom indent-guides-scope-lines 3
  "The smallest number of lines of a node that can be the scope.
See `indent-guides-scope-nodes'."
  :type 'natnum
  :version "32.1")

(defvar-local indent-guides--node-regexp nil
  "Regexp that matches the types of the nodes that can be a scope.")

(defun indent-guides--scope-p (node pos column)
  "Return non-nil if NODE can be the scope of a line whose text is at POS.
If NODE ends before POS, its first line must be indented less than COLUMN.
A node that begins after POS cannot be its scope."
  (let ((beg (treesit-node-start node))
        (end (treesit-node-end node)))
    (and (string-match-p indent-guides--node-regexp (treesit-node-type node))
         ;; The keyword `class' has the type of a node too.
         (treesit-node-check node 'named)
         (progn
           (goto-char beg)
           (and (<= beg pos)
                (or (<= pos end) (< (current-indentation) column))))
         (zerop (forward-line (1- indent-guides-scope-lines)))
         ;; A node can end after the newline of its last line.
         (< (point) end))))

(defun indent-guides--inner-scope (pos)
  "Return the innermost scope that begins after POS on the same line.
For example, this is the function in \"f = () => {\".  Value is nil if no
such node goes on after the line."
  (goto-char pos)
  (let* ((end (pos-eol))
         (node (treesit-parent-until
                (treesit-node-on (1- end) (min (1+ end) (point-max))
                                 treesit-primary-parser)
                (lambda (node)
                  (or (<= (treesit-node-start node) pos)
                      (indent-guides--scope-p node end 0)))
                t)))
    (and node (> (treesit-node-start node) pos) node)))

(defun indent-guides--scope (pos)
  "Return the scope of POS as a cons cell (BEG . END), or nil.
POS is where the text of a line begins.  An empty line belongs to the nodes
before it, and a blank line to those whose first line is indented less."
  (save-excursion
    (save-restriction
      ;; Font Lock mode widens too.  Otherwise the parser would have to
      ;; switch between two texts.
      (widen)
      (goto-char pos)
      (let ((blank (eolp))
            (column (cond ((not (eolp)) 0)
                          ((bolp) most-positive-fixnum)
                          (t (current-column)))))
        (when blank
          (skip-chars-backward " \t\n")
          (unless (bobp) (forward-char -1)))
        (let ((node (treesit-parent-until
                     (treesit-node-at (point) treesit-primary-parser)
                     (lambda (node)
                       (indent-guides--scope-p node pos column))
                     t)))
          (unless (or blank (and node (= (treesit-node-start node) pos)))
            (setq node (or (indent-guides--inner-scope pos) node)))
          (when node
            (cons (treesit-node-start node)
                  (max (1+ pos) (treesit-node-end node)))))))))

(defun indent-guides--set-scope-function ()
  "Set `indent-guides-scope-function' if the buffer has a syntax tree."
  (when-let* (((treesit-available-p))
              (parser treesit-primary-parser)
              (types (alist-get (treesit-parser-language parser)
                                indent-guides-scope-nodes)))
    (setq indent-guides--node-regexp
          (concat "\\`" (regexp-opt (mapcar #'symbol-name types)) "\\'")
          indent-guides-scope-function #'indent-guides--scope)))

(defun indent-guides--spacing ()
  "Return the number of columns of a level of indentation in this buffer.
This is the value of a variable with a name like `python-indent-offset',
or else that of `standard-indent'."
  (or (seq-some
       (lambda (mode)
         (let ((name (replace-regexp-in-string "-mode\\'" ""
                                                (symbol-name mode))))
           (seq-some
            (lambda (variable)
              (let ((value (and variable (boundp variable)
                                (symbol-value variable))))
                (and (integerp value) (> value 0) value)))
            (cons (alist-get mode '((lisp-data-mode . lisp-body-indent)
                                    (scheme-mode . lisp-body-indent)
                                    (nxml-mode . nxml-child-indent)
                                    (octave-mode . octave-block-offset)
                                    (f90-mode . f90-do-indent)
                                    (js-json-mode . js-indent-level)
                                    (makefile-mode . tab-width)
                                    ;; Modes of packages.
                                    (coffee-mode . coffee-tab-width)
                                    (elixir-mode . elixir-smie-indent-basic)
                                    (go-mode . tab-width)
                                    (haskell-mode
                                     . haskell-indentation-left-offset)
                                    (nix-mode . tab-width)
                                    (scala-mode . scala-indent:step)
                                    (swift-mode . swift-mode:basic-offset)
                                    (web-mode
                                     . web-mode-markup-indent-offset)))
                  (mapcan (lambda (prefix)
                            (mapcar (lambda (suffix)
                                      (intern-soft (concat prefix suffix)))
                                    '("-indent-offset" "-indent-level"
                                      "-basic-offset")))
                          (list (symbol-name mode)
                                name
                                (replace-regexp-in-string
                                 "-\\(ts\\|base\\)\\'" "" name)))))))
       (derived-mode-all-parents major-mode))
      (and (bound-and-true-p c-buffer-is-cc-mode)
           (integerp (bound-and-true-p c-basic-offset))
           c-basic-offset)
      standard-indent))

(defvar-local indent-guides--found nil
  "The value of `indent-guides' if this file has found it.")

(defvar-local indent-guides--saved nil
  "The value of `indent-guides' that something else has set.")

(defun indent-guides--explicit-p ()
  "Return non-nil if something else has set `indent-guides'."
  (or (assq 'indent-guides file-local-variables-alist)
      (not (memq indent-guides (list nil indent-guides--found)))))

(defun indent-guides--set-spacing ()
  "Set `indent-guides' unless something else has set it."
  (unless (indent-guides--explicit-p)
    (setq indent-guides (setq indent-guides--found
                              (indent-guides--spacing)))))

;;;###autoload
(define-minor-mode indent-guides-mode
  "Toggle indent guides, vertical lines at the levels of the indentation.
If the variable `indent-guides' has no value in the buffer, the mode sets
it to the number of columns that the major mode indents by.  The first
guide is at that column.  Lines have guides up to their own indentation,
but text that is aligned with an open bracket is only one level deeper than
the line with that bracket.

`indent-guides-highlight' says which guide stands out as that of point.  If
the buffer uses tree-sitter, guides outside of the function, type,
statement or YAML block around point are dimmer, see
`indent-guides-scope-nodes'.  They are hidden if `indent-guides-scope-only'
is non-nil.

The faces are `indent-guide', `indent-guide-current' and
`indent-guide-outside'.  See also `indent-guides-dashed',
`indent-guides-depth-faces' for a color for each level, and
`indent-guides-flat-brackets' for fewer guides in brackets."
  :lighter nil
  (kill-local-variable 'indent-guides-scope-function)
  (cond
   (indent-guides-mode
    (unless indent-guides-character
      (setq indent-guides-character
            (if (char-displayable-p ?\u2502) ?\u2502 ?|)))
    (unless indent-guides
      (setq indent-guides indent-guides--saved))
    (indent-guides--set-spacing)
    ;; Other functions on the mode hooks and local variables can still
    ;; change what the major mode indents by.
    (add-hook 'after-change-major-mode-hook #'indent-guides--set-spacing 90 t)
    (indent-guides--set-scope-function))
   (t
    (remove-hook 'after-change-major-mode-hook #'indent-guides--set-spacing t)
    (when (and indent-guides (indent-guides--explicit-p))
      (setq indent-guides--saved indent-guides))
    (setq indent-guides nil))))

(provide 'indent-guides)

;;; indent-guides.el ends here
