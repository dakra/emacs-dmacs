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

/* A string with the text property `pcre' on all of its characters is a
   regexp in the syntax of PCRE2.  The reader makes such strings from
   #"...", and the function `pcre' from other strings.  search.c
   compiles them with epcre_compile instead of re_compile_pattern, and
   re_search_2 and re_match_2 pass them on to the functions here, so all
   search functions of Lisp take both kinds of regexps.  */

#include <config.h>

#include <math.h>

#include <c-ctype.h>

#include "lisp.h"
#include "character.h"
#include "intervals.h"
#include "regex-emacs.h"
#include "pcre-emacs.h"

#ifdef HAVE_PCRE2
# define PCRE2_CODE_UNIT_WIDTH 8
# include <pcre2.h>
# include "systime.h"
#endif

/* Return true if STRING is a PCRE regexp, false if it is one in the
   syntax of Emacs.  Signal an error if it has parts of both.  */

bool
epcre_regexp_p (Lisp_Object string)
{
  INTERVAL i = string_intervals (string);
  if (!i)
    return false;
  if (LEAF_INTERVAL_P (i))
    return !NILP (textget (i->plist, Qpcre));

  bool some = false, all = true;
  for (i = find_interval (i, 0); i; i = next_interval (i))
    if (NILP (textget (i->plist, Qpcre)))
      all = false;
    else
      some = true;
  if (some && !all)
    xsignal1 (Qinvalid_regexp,
	      build_string ("Mix of PCRE and Emacs regexp syntax"));
  return some;
}

/* Mark STRING, which must be a new string, as a PCRE regexp.  */

Lisp_Object
epcre_make_regexp (Lisp_Object string)
{
  if (SCHARS (string) > 0)
    Fset_text_properties (make_fixnum (0), make_fixnum (SCHARS (string)),
			  list2 (Qpcre, Qt), string);
  return string;
}

#ifdef HAVE_PCRE2

struct epcre_pattern
{
  pcre2_code *code;

  /* The same regexp with a callout at its end, which rejects matches
     that end in the wrong place.  Compiled when it is first needed; null
     before that, and if it does not compile.  */
  pcre2_code *bounded_code;
  bool bounded_compiled;

  pcre2_match_data *match_data;

  /* What to compile 'bounded_code' from.  The first SETTINGS_LENGTH bytes
     of TEXT are settings such as (*UCP), which only count at the start.  */
  char *text;
  ptrdiff_t text_length;
  ptrdiff_t settings_length;
  uint32_t options;

  /* True if the text to match has multibyte characters.  */
  bool utf;

  /* True if a match can depend on where the search for it started, because
     of \G or a verb such as (*SKIP).  */
  bool start_matters;

  /* True if a match can depend on the text after it, other than on a
     newline there.  */
  bool looks_ahead;

  /* How often the pattern was used without the JIT compiler, or -1 if
     it has compiled the pattern.  */
  int uses;
};

/* The text of a search.  The offsets are bytes from the start of TEXT.  */

struct subject
{
  struct epcre_pattern *pattern;
  PCRE2_SPTR text;
  PCRE2_SIZE length;

  /* No match may end after this offset, but assertions can look at the
     text there.  If EXACT, all matches must end at this offset.  */
  PCRE2_SIZE stop;
  bool exact;

  /* True if a match that ends after STOP was found.  */
  bool past_stop;

  /* True if the pattern's 'bounded_code' takes too long.  */
  bool bounded_failed;

  /* Where the last match starts, not counting the effect of \K.  */
  PCRE2_SIZE found;
};

/* The number of the callout at the end of 'bounded_code'.  */
#define END_CALLOUT 255

/* True if a match of S can end at OFFSET.  */

static bool
valid_end_p (struct subject *s, PCRE2_SIZE offset)
{
  return s->exact ? offset == s->stop : offset <= s->stop;
}

static pcre2_compile_context *compile_context;
static pcre2_match_context *match_context;

static int
check_callout (pcre2_callout_block *block, void *subject)
{
  return (block->callout_number == END_CALLOUT
	  && !valid_end_p (subject, block->current_position));
}

static void
init_contexts (void)
{
  compile_context = pcre2_compile_context_create (NULL);
  match_context = pcre2_match_context_create (NULL);
  if (!compile_context || !match_context)
    memory_full (SIZE_MAX);
  pcre2_set_newline (compile_context, PCRE2_NEWLINE_LF);

  /* Without a stack of its own, compiled code has 32 KiB of the C stack.
     It is not used by two matches at a time.  */
  pcre2_jit_stack *stack
    = pcre2_jit_stack_create (32 * 1024, 8 * 1024 * 1024, NULL);
  if (stack)
    pcre2_jit_stack_assign (match_context, NULL, stack);
}

static AVOID
signal_compile_error (int code, Lisp_Object pattern, PCRE2_SIZE offset)
{
  AUTO_STRING (format, "%s (at character %d)");
  char message[256];

  /* The negative codes are for text that is not valid UTF-8.  */
  if (code < 0)
    xsignal1 (Qinvalid_regexp,
	      build_string ("Raw byte or non-Unicode character"));

  pcre2_get_error_message (code, (PCRE2_UCHAR *) message, sizeof message);
  message[0] = c_toupper (message[0]);
  offset = min (offset, SBYTES (pattern));
  xsignal1 (Qinvalid_regexp,
	    CALLN (Fformat, format, build_string (message),
		   make_fixnum (STRING_MULTIBYTE (pattern)
				? string_byte_to_char (pattern, offset)
				: offset)));
}

/* Return true if the LENGTH bytes at TEXT contain one of the N strings in
   PARTS.  */

static bool
contains (char const *text, ptrdiff_t length,
	  char const *const *parts, int n)
{
  for (int i = 0; i < n; i++)
    if (memmem (text, length, parts[i], strlen (parts[i])))
      return true;
  return false;
}

/* Return the length of the settings such as (*UCP) at the start of the
   regexp TEXT.  */

static ptrdiff_t
settings_length (char const *text)
{
  static char const *const verbs[]
    = { "ACCEPT", "COMMIT", "F", "FAIL", "PRUNE", "SKIP", "THEN" };
  char const *p = text;
  while (p[0] == '(' && p[1] == '*')
    {
      char const *name = p + 2;
      size_t n = strspn (name, "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_=");
      if (name[n] != ')')
	break;
      for (int i = 0; i < countof (verbs); i++)
	if (strlen (verbs[i]) == n && memcmp (verbs[i], name, n) == 0)
	  return p - text;
      p = name + n + 1;
    }
  return p - text;
}

/* Compile PATTERN, a PCRE regexp, into BUFP, for matching text whose
   characters are multibyte if MULTIBYTE.  Ignore case if BUFP has a
   translation table.  */

void
epcre_compile (struct re_pattern_buffer *bufp, Lisp_Object pattern,
	       bool multibyte)
{
  if (!match_context)
    init_contexts ();

  Lisp_Object string = pattern;

  /* In unibyte text each byte is a character.  A pattern with characters
     that are not bytes is still compiled as Unicode for it, because most
     unibyte strings are ASCII, where that makes no difference.  */
  bool utf = multibyte;
  if (!multibyte && STRING_MULTIBYTE (pattern))
    {
      ptrdiff_t i = 0, i_byte = 0;
      while (!utf && i < SCHARS (pattern))
	{
	  int c = fetch_string_char_advance (pattern, &i, &i_byte);
	  utf = !(SINGLE_BYTE_CHAR_P (c) || CHAR_BYTE8_P (c));
	}
      if (!utf)
	pattern = string_make_unibyte (pattern);
    }
  else if (utf && !STRING_MULTIBYTE (pattern))
    pattern = Fstring_to_multibyte (pattern);

  /* PCRE2_MATCH_INVALID_UTF is for raw bytes and the characters outside
     of Unicode, which no pattern matches.  */
  uint32_t options = (PCRE2_MULTILINE | PCRE2_ALT_CIRCUMFLEX
		      | PCRE2_NEVER_BACKSLASH_C | PCRE2_USE_OFFSET_LIMIT
		      | (NILP (bufp->translate) ? 0 : PCRE2_CASELESS)
		      | (utf ? PCRE2_UCP | PCRE2_MATCH_INVALID_UTF : 0));

  int error;
  PCRE2_SIZE error_offset;
  pcre2_code *code = pcre2_compile (SDATA (pattern), SBYTES (pattern), options,
				    &error, &error_offset, compile_context);
  if (!code && !utf)
    {
      /* It can have an escape such as \x{2014}.  */
      int utf_error;
      PCRE2_SIZE utf_error_offset;
      if (!STRING_MULTIBYTE (string))
	string = Fstring_to_multibyte (string);
      options |= PCRE2_UCP | PCRE2_MATCH_INVALID_UTF;
      code = pcre2_compile (SDATA (string), SBYTES (string), options,
			    &utf_error, &utf_error_offset, compile_context);
      if (code)
	{
	  utf = true;
	  pattern = string;
	}
    }
  if (!code)
    signal_compile_error (error, pattern, error_offset);

  struct epcre_pattern *p = xzalloc (sizeof *p);
  p->code = code;
  p->match_data = pcre2_match_data_create_from_pattern (code, NULL);
  if (!p->match_data)
    memory_full (SIZE_MAX);
  p->text = xmalloc (SBYTES (pattern) + 1);
  memcpy (p->text, SDATA (pattern), SBYTES (pattern) + 1);
  p->text_length = SBYTES (pattern);
  p->options = options;
  p->utf = utf;

  static char const *const start_parts[] = { "\\G", "(*" };
  static char const *const ahead_parts[]
    = { "(?=", "(?!", "(?*", "(*", "\\b", "\\B", "\\z", "\\Z", "\\X", "\\R",
	"[:<:]", "[:>:]",
	/* What these match is not given back to match less.  */
	"(?>", "++", "*+", "?+", "}+",
	/* They can change what "$" matches.  */
	"(?-", "(?^" };
  p->settings_length = settings_length (p->text);
  char const *rest = p->text + p->settings_length;
  ptrdiff_t rest_length = p->text_length - p->settings_length;
  p->start_matters = contains (rest, rest_length, start_parts,
			       countof (start_parts));
  p->looks_ahead = contains (rest, rest_length, ahead_parts,
			     countof (ahead_parts));
  bufp->pcre = p;
  bufp->re_nsub = pcre2_get_ovector_count (p->match_data) - 1;
}

/* Free the PCRE regexp in BUFP, if there is one.  */

void
epcre_free (struct re_pattern_buffer *bufp)
{
  struct epcre_pattern *p = bufp->pcre;
  if (p)
    {
      pcre2_code_free (p->code);
      pcre2_code_free (p->bounded_code);
      pcre2_match_data_free (p->match_data);
      xfree (p->text);
      xfree (p);
      bufp->pcre = NULL;
    }
}

/* Return P's 'bounded_code'.  */

static pcre2_code *
bounded_code (struct epcre_pattern *p)
{
  if (!p->bounded_compiled)
    {
      static char const prefix[] = "(?:";
      /* The \E is for a regexp that ends in a quotation, where it does
	 nothing else, the newline for one that ends in a comment.  The
	 callout does not count when the regexp recurses into itself.  */
      static char const *const suffixes[]
	= { "\\E)(?(R)|(?C255))", "\n)(?(R)|(?C255))" };
      ptrdiff_t prefix_length = strlen (prefix);
      ptrdiff_t length = prefix_length + p->text_length;
      char *text = xmalloc (length + strlen (suffixes[0]) + 1);
      memcpy (text, p->text, p->settings_length);
      memcpy (text + p->settings_length, prefix, prefix_length);
      memcpy (text + p->settings_length + prefix_length,
	      p->text + p->settings_length,
	      p->text_length - p->settings_length);
      for (int i = 0; i < countof (suffixes) && !p->bounded_code; i++)
	{
	  int error;
	  PCRE2_SIZE error_offset;
	  strcpy (text + length, suffixes[i]);
	  /* A repetition must be able to give back characters when the
	     callout rejects the match.  */
	  p->bounded_code
	    = pcre2_compile ((PCRE2_SPTR) text, length + strlen (suffixes[i]),
			     p->options | PCRE2_NO_AUTO_POSSESS,
			     &error, &error_offset, compile_context);
	}
      xfree (text);
      if (p->bounded_code)
	pcre2_jit_compile (p->bounded_code, PCRE2_JIT_COMPLETE);
      p->bounded_compiled = true;
    }
  return p->bounded_code;
}

/* Use CODE to find the first match in the first LENGTH bytes of S that
   starts at an offset between FROM and TO.  Return a positive number if
   there is one, else an error code of PCRE2.  */

static int
run_code (struct subject *s, pcre2_code *code, PCRE2_SIZE length,
	  PCRE2_SIZE from, PCRE2_SIZE to, uint32_t options)
{
  pcre2_match_data *match_data = s->pattern->match_data;

  pcre2_set_offset_limit (match_context, to);
  pcre2_set_callout (match_context, check_callout, s);
  int rc = pcre2_match (code, s->text, length, from, options,
			match_data, match_context);
  s->found = pcre2_get_startchar (match_data);
  if (rc == PCRE2_ERROR_JIT_STACKLIMIT)
    {
      /* This can take hundreds of megabytes, which stay allocated as long
	 as the match data.  */
      pcre2_match_data *data
	= pcre2_match_data_create_from_pattern (code, NULL);
      if (!data)
	memory_full (SIZE_MAX);
      rc = pcre2_match (code, s->text, length, from, options | PCRE2_NO_JIT,
			data, match_context);
      s->found = pcre2_get_startchar (data);
      memcpy (pcre2_get_ovector_pointer (match_data),
	      pcre2_get_ovector_pointer (data),
	      (2 * pcre2_get_ovector_count (data)
	       * sizeof *pcre2_get_ovector_pointer (data)));
      pcre2_match_data_free (data);
    }

  /* A search that starts at a raw byte goes on after it.  */
  if (rc > 0 && s->found > to)
    rc = PCRE2_ERROR_NOMATCH;
  return rc;
}

/* Find the first match in S that starts at an offset between FROM and TO.
   Return a positive number if there is one, else an error code of
   PCRE2.  */

static int
first_match (struct subject *s, PCRE2_SIZE from, PCRE2_SIZE to)
{
  struct epcre_pattern *p = s->pattern;
  PCRE2_SIZE *offsets = pcre2_get_ovector_pointer (p->match_data);
  int rc;

  /* The JIT compiler takes longer than some matches in short texts.  In
     long ones the interpreter is slow, because it checks all of the
     remaining text for invalid characters each time.  */
  if (p->uses >= 0 && (++p->uses > 5 || s->length - from > 500))
    {
      p->uses = -1;
      pcre2_jit_compile (p->code, PCRE2_JIT_COMPLETE);
    }

  if (!s->exact && !s->past_stop)
    {
      rc = run_code (s, p->code, s->length, from, to, 0);
      if (rc == PCRE2_ERROR_NOMATCH || s->stop == s->length
	  || (rc > 0 && offsets[1] <= s->stop))
	return rc;
      s->past_stop = true;
      if (rc < 0)
	s->bounded_failed = true;
      else if (!p->start_matters)
	from = s->found;
    }

  pcre2_code *code = bounded_code (p);
  if (!code)
    return PCRE2_ERROR_MATCHLIMIT;
  if (!s->bounded_failed)
    {
      rc = run_code (s, code, s->length, from, to, 0);
      if (rc < 0 && rc != PCRE2_ERROR_NOMATCH)
	s->bounded_failed = true;
    }
  if (s->bounded_failed)
    {
      /* There are too many ways to end the match after STOP.  Let the text
	 end there, unless that could change what matches.  */
      if (p->looks_ahead && s->stop < s->length)
	return PCRE2_ERROR_MATCHLIMIT;
      rc = run_code (s, code, s->stop, from, min (to, s->stop),
		     (s->stop == s->length || s->text[s->stop] == '\n'
		      ? 0 : PCRE2_NOTEOL));
    }
  /* (*ACCEPT) skips the callout.  */
  return (rc > 0 && !valid_end_p (s, offsets[1])
	  ? PCRE2_ERROR_NOMATCH : rc);
}

/* True if a character of S starts at OFFSET, or S ends there.  */

static bool
char_start_p (struct subject *s, PCRE2_SIZE offset)
{
  return (!s->pattern->utf || offset >= s->length
	  || CHAR_HEAD_P (s->text[offset]));
}

/* Like first_match, but find the last match.  */

static int
last_match (struct subject *s, PCRE2_SIZE from, PCRE2_SIZE to)
{
  int rc = first_match (s, from, to);
  if (rc < 0)
    return rc;

  /* The last match starts between FOUND and TO.  Halve that distance
     until it is zero.  */
  PCRE2_SIZE found = s->found;
  while (found < to)
    {
      PCRE2_SIZE middle = found + (to - found + 1) / 2;
      while (middle <= to && !char_start_p (s, middle))
	middle++;
      rc = middle <= to ? first_match (s, middle, to) : PCRE2_ERROR_NOMATCH;
      if (rc > 0)
	found = s->found;
      else if (rc == PCRE2_ERROR_NOMATCH)
	to = found + (to - found + 1) / 2 - 1;
      else
	return rc;
    }
  return rc > 0 ? rc : first_match (s, found, found);
}

/* Fill S with the part of the text that a search with BUFP can look at,
   if it starts matches at positions between FROM and TO and lets none end
   after STOP.  The text consists of two strings like that of re_search_2,
   but the part must be in one of them.  Return the position of the part.  */

static ptrdiff_t
init_subject (struct subject *s, struct re_pattern_buffer *bufp,
	      const char *string1, ptrdiff_t size1,
	      const char *string2, ptrdiff_t size2,
	      ptrdiff_t from, ptrdiff_t to, ptrdiff_t stop)
{
  ptrdiff_t start = max (0, from - EPCRE_CONTEXT);
  ptrdiff_t end = min (size1 + size2, max (to, stop) + EPCRE_CONTEXT);
  if (start < size1 && size1 < end)
    emacs_abort ();
  s->pattern = bufp->pcre;
  s->text = (PCRE2_SPTR) (size1 <= start
			  ? string2 + (start - size1) : string1 + start);
  s->length = end - start;
  s->stop = stop - start;
  s->exact = bufp->pcre_exact;
  s->past_stop = s->bounded_failed = false;
  return start;
}

/* Set REGS to the groups of the last match with BUFP, in a subject that
   starts at START.  */

static void
set_registers (struct re_registers *regs, struct re_pattern_buffer *bufp,
	       ptrdiff_t start)
{
  ptrdiff_t n = bufp->re_nsub + 1;
  PCRE2_SIZE *offsets = pcre2_get_ovector_pointer (bufp->pcre->match_data);

  if (regs->num_regs < n)
    {
      n = max (n, 30);
      regs->start = xnrealloc (regs->start, n, sizeof *regs->start);
      regs->end = xnrealloc (regs->end, n, sizeof *regs->end);
      regs->num_regs = n;
    }
  for (ptrdiff_t i = 0; i < regs->num_regs; i++)
    if (i <= bufp->re_nsub && offsets[2 * i] != PCRE2_UNSET)
      {
	regs->end[i] = start + offsets[2 * i + 1];
	regs->start[i] = min (start + offsets[2 * i], regs->end[i]);
      }
    else
      regs->start[i] = regs->end[i] = -1;
}

/* A search goes through the text in blocks and can be quit between
   them.  */

struct block
{
  ptrdiff_t size;

  /* The size of the block before this one and the seconds per byte that it
     took, and when it ended.  All zero in the first block.  */
  ptrdiff_t last_size;
  double last_rate;
  struct timespec last_end;
};

/* Set the size of B for the next block, such that it takes about 20
   milliseconds.  */

static void
next_block (struct block *b)
{
  struct timespec now = current_timespec ();
  ptrdiff_t size = b->size;

  /* The time of the first block is not known.  */
  double elapsed = 0, rate = HUGE_VAL;
  if (b->last_size)
    {
      elapsed = timespectod (timespec_sub (now, b->last_end));
      rate = elapsed / size;
    }

  /* If larger blocks take less time per byte, most of the time does not
     depend on the size.  This is so if each block looks at all of the
     remaining text.  */
  if (elapsed < 0.02
      || (size > b->last_size && rate < 0.75 * b->last_rate)
      || (size < b->last_size && rate > 1.5 * b->last_rate))
    b->size = min (size * 2, 1 << 30);
  else
    b->size = max (1, size / 8);
  b->last_size = size;
  b->last_rate = rate;
  b->last_end = now;
}

/* Like re_search_2, for a PCRE regexp.  */

ptrdiff_t
epcre_search_2 (struct re_pattern_buffer *bufp,
		const char *string1, ptrdiff_t size1,
		const char *string2, ptrdiff_t size2,
		ptrdiff_t startpos, ptrdiff_t range,
		struct re_registers *regs, ptrdiff_t stop)
{
  if (startpos < 0 || startpos > size1 + size2)
    return -1;

  ptrdiff_t endpos = clip_to_bounds (0, startpos + range, size1 + size2);
  ptrdiff_t from = min (startpos, endpos), to = max (startpos, endpos);
  struct subject s;
  ptrdiff_t start = init_subject (&s, bufp, string1, size1, string2, size2,
				  from, to, stop);
  /* A backward search looks for a match at each position on its own if
     where it starts matters.  */
  struct block block
    = { .size = range >= 0 ? 256 : s.pattern->start_matters ? 0 : 16 };
  int rc;
  from -= start;
  to -= start;

  while (true)
    {
      ptrdiff_t next;
      bool last_block;
      if (range >= 0)
	{
	  last_block = to - from <= block.size || s.pattern->start_matters;
	  next = last_block ? to : from + block.size;
	  rc = first_match (&s, from, next);
	  for (from = next + 1; from < to && !char_start_p (&s, from); )
	    from++;
	}
      else
	{
	  last_block = to - from <= block.size;
	  next = last_block ? from : to - block.size;
	  while (next > from && !char_start_p (&s, next))
	    next--;
	  rc = last_match (&s, next, to);
	  to = next - 1;
	}
      if (rc != PCRE2_ERROR_NOMATCH)
	break;
      if (last_block)
	return -1;
      if (!s.pattern->start_matters)
	next_block (&block);
      maybe_quit ();
    }

  if (rc < 0)
    return -2;
  if (regs)
    set_registers (regs, bufp, start);
  return start + pcre2_get_ovector_pointer (s.pattern->match_data)[0];
}

/* Like re_match_2, for a PCRE regexp.  */

ptrdiff_t
epcre_match_2 (struct re_pattern_buffer *bufp,
	       const char *string1, ptrdiff_t size1,
	       const char *string2, ptrdiff_t size2,
	       ptrdiff_t pos, struct re_registers *regs, ptrdiff_t stop)
{
  struct subject s;
  ptrdiff_t start = init_subject (&s, bufp, string1, size1, string2, size2,
				  pos, pos, stop);
  int rc = first_match (&s, pos - start, pos - start);
  if (rc < 0)
    return rc == PCRE2_ERROR_NOMATCH ? -1 : -2;
  if (regs)
    set_registers (regs, bufp, start);
  return (start + pcre2_get_ovector_pointer (s.pattern->match_data)[1]) - pos;
}

#else /* !HAVE_PCRE2 */

void
epcre_compile (struct re_pattern_buffer *bufp, Lisp_Object pattern,
	       bool multibyte)
{
  error ("This Emacs was built without PCRE2");
}

void
epcre_free (struct re_pattern_buffer *bufp)
{
}

ptrdiff_t
epcre_search_2 (struct re_pattern_buffer *bufp,
		const char *string1, ptrdiff_t size1,
		const char *string2, ptrdiff_t size2,
		ptrdiff_t startpos, ptrdiff_t range,
		struct re_registers *regs, ptrdiff_t stop)
{
  emacs_abort ();
}

ptrdiff_t
epcre_match_2 (struct re_pattern_buffer *bufp,
	       const char *string1, ptrdiff_t size1,
	       const char *string2, ptrdiff_t size2,
	       ptrdiff_t pos, struct re_registers *regs, ptrdiff_t stop)
{
  emacs_abort ();
}

#endif /* !HAVE_PCRE2 */

DEFUN ("pcre-available-p", Fpcre_available_p, Spcre_available_p, 0, 0, 0,
       doc: /* Return t if this Emacs can search for PCRE regexps.
See `pcre'.  */
       attributes: const)
  (void)
{
#ifdef HAVE_PCRE2
  return Qt;
#else
  return Qnil;
#endif
}

DEFUN ("pcre", Fpcre, Spcre, 1, 1, 0,
       doc: /* Return a copy of the string REGEXP that is a PCRE regexp.
Functions such as `re-search-forward', `looking-at' and `string-match'
take the result as a regexp with the syntax of Perl, as PCRE2 implements
it, instead of the syntax of Emacs.  The result has the text property
`pcre' and no other text properties.

In Lisp code, #"\\d+" is the same as (pcre "\\\\d+"): in this read syntax a
backslash stands for itself, and a double quote after it does not end the
string.

`concat' and similar functions keep the text property, but a regexp with
PCRE and Emacs syntax in it is an error.  To match a string literally in a
PCRE regexp, use `pcre-quote'.

Case is ignored if `case-fold-search' is non-nil, as in other regexps.
"^" and "$" match at each line, and "." does not match a newline.
Nothing matches raw bytes in multibyte text, and `search-spaces-regexp'
has no effect.  */)
  (Lisp_Object regexp)
{
  CHECK_STRING (regexp);
  return epcre_make_regexp (make_specified_string (SSDATA (regexp),
						   SCHARS (regexp),
						   SBYTES (regexp),
						   STRING_MULTIBYTE (regexp)));
}

DEFUN ("pcre-regexp-p", Fpcre_regexp_p, Spcre_regexp_p, 1, 1, 0,
       doc: /* Return t if OBJECT is a PCRE regexp, as `pcre' returns it.
Signal an error if it is a string with parts in both kinds of syntax.  */)
  (Lisp_Object object)
{
  return STRINGP (object) && epcre_regexp_p (object) ? Qt : Qnil;
}

DEFUN ("pcre-quote", Fpcre_quote, Spcre_quote, 1, 1, 0,
       doc: /* Return a PCRE regexp that matches exactly STRING and nothing else.
This is like `regexp-quote', for a regexp as `pcre' returns it.  */)
  (Lisp_Object string)
{
  CHECK_STRING (string);

  USE_SAFE_ALLOCA;
  char *quoted;
  SAFE_NALLOCA (quoted, 2, SBYTES (string));
  char *out = quoted;
  for (ptrdiff_t i = 0; i < SBYTES (string); i++)
    {
      char c = SREF (string, i);
      if (c && strchr ("\\^$.|?*+()[]{}", c))
	*out++ = '\\';
      *out++ = c;
    }
  Lisp_Object result
    = make_specified_string (quoted, SCHARS (string) + (out - quoted
							- SBYTES (string)),
			     out - quoted, STRING_MULTIBYTE (string));
  SAFE_FREE ();
  return epcre_make_regexp (result);
}

void
syms_of_pcre (void)
{
  DEFSYM (Qpcre, "pcre");

  DEFVAR_LISP ("pcre--match-to-bound", Vpcre__match_to_bound,
	       doc: /* A PCRE regexp that must match up to the bound of the search.
The bound of a backward search is where it starts, and that of
`looking-at' the end of the accessible portion of the buffer.
This is compared with `eq' to the regexps that are searched for.  */);
  Vpcre__match_to_bound = Qnil;

  defsubr (&Spcre_available_p);
  defsubr (&Spcre);
  defsubr (&Spcre_regexp_p);
  defsubr (&Spcre_quote);
}
