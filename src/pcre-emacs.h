/* PCRE2 regexps for GNU Emacs

Copyright (C) 2026 Free Software Foundation, Inc.

This file is part of GNU Emacs.

GNU Emacs is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or (at
your option) any later version.

GNU Emacs is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with GNU Emacs.  If not, see <https://www.gnu.org/licenses/>.  */

#ifndef EMACS_PCRE_H
#define EMACS_PCRE_H

#include "lisp.h"

struct re_pattern_buffer;
struct re_registers;

/* How many bytes before the first and after the last position of a
   search the assertions of a pattern can look at.  */
enum { EPCRE_CONTEXT = 1024 };

extern bool epcre_regexp_p (Lisp_Object);
extern Lisp_Object epcre_make_regexp (Lisp_Object);
extern void epcre_compile (struct re_pattern_buffer *, Lisp_Object, bool);
extern void epcre_free (struct re_pattern_buffer *);
extern ptrdiff_t epcre_search_2 (struct re_pattern_buffer *,
				 const char *, ptrdiff_t,
				 const char *, ptrdiff_t,
				 ptrdiff_t, ptrdiff_t,
				 struct re_registers *, ptrdiff_t);
extern ptrdiff_t epcre_match_2 (struct re_pattern_buffer *,
				const char *, ptrdiff_t,
				const char *, ptrdiff_t,
				ptrdiff_t, struct re_registers *, ptrdiff_t);

#endif /* EMACS_PCRE_H */
