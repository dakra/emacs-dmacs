/* Indent guides, vertical lines at the levels of the indentation.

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

/* After redisplay has laid out a window, update_indent_guides computes
   the guides of each row from the text and marks the glyphs that they
   are on.  If redisplay kept a row whose guides are different now, its
   copy in the desired matrix gets the new marks.  As GLYPH_EQUAL_P
   compares the marks, update_window draws no more than what changed.

   On a graphical display, draw_glyphs calls draw_indent_guides to draw
   the guides over the glyphs.  On a text terminal, a guide is a character
   in the place of a blank.  */

#include <config.h>

#include "lisp.h"
#include "character.h"
#include "buffer.h"
#include "frame.h"
#include "window.h"
#include "termhooks.h"
#include "syntax.h"
#include "dispextern.h"

#ifdef HAVE_WINDOW_SYSTEM
#include TERM_HEADER
#include "font.h"
#endif

/* Search at most this many lines for the lines around a line.  */
enum { MAX_LINES = 2000 };

/* Consider at most this many levels of indentation.  */
enum { MAX_LEVELS = 64 };

/* The largest number of guides on a line.  */
enum { MAX_GUIDES = 200 };

/* Search at most this many bytes for the end of a comment, and for an open
   bracket.  */
enum { MAX_COMMENT = 20000, MAX_BRACKET = 5000 };

/* The kinds of guides, as indices of the members of struct
   indent_guides.  */
enum { ORDINARY, CURRENT, OUTSIDE };

/* The indentation of a line.  */
struct indentation
{
  /* Start of the line, and of the text after the indentation.  */
  ptrdiff_t beg, beg_byte, text, text_byte;

  /* The column of the text.  */
  int col;

  /* True if there is no text.  */
  bool blank_p;

  /* True if there are less indented lines between this one and the one that
     it is nested in.  */
  bool skipped_p;
};

/* A line that others can be nested in.  */
struct indent_level
{
  /* The column and position of its text.  */
  int col;
  ptrdiff_t text_byte;

  /* The number of its guides, and how many less than their depth says the
     lines that are nested in it have.  */
  int count, excess;

  /* The end of the comment that it starts, or TEXT_BYTE.  */
  ptrdiff_t text_end;

  /* The end of the comment that it is in, and the largest number of guides
     of the lines before that.  */
  ptrdiff_t comment_end;
  int limit;

  /* True if it is in one of `indent-guides-flat-brackets'.  */
  bool flat_p;

  /* Like the one of struct indentation.  */
  bool skipped_p;
};

/* The lines that a line is nested in, the outermost first, and the line
   itself.  */
struct indent_levels
{
  int n;
  struct indent_level v[MAX_LEVELS];
};

/* The guides of a row.  */
struct row_guides
{
  int vpos;
  struct indentation line;
  int count;
};

/* The arguments of mark_glyphs that are the same for a row.  The first
   HIDDEN guides are not shown.  */
struct guide_marks
{
  struct window *w;
  int spacing, count, outside, current, hidden;
};


/***********************************************************************
			The number of guides
 ***********************************************************************/

/* Return the column after the character C at column COL.  */

static int
next_column (int col, int c)
{
  if (c != '\t')
    return col + 1;
  int width = SANE_TAB_WIDTH (current_buffer);
  return col + width - col % width;
}

/* Set *LINE to the indentation of the line that starts at BEG.  */

static void
scan_indentation (ptrdiff_t beg, ptrdiff_t beg_byte, struct indentation *line)
{
  ptrdiff_t byte = beg_byte;
  int col = 0, c = '\n';

  while (byte < ZV_BYTE
	 && (c = FETCH_BYTE (byte), c == ' ' || c == '\t')
	 && col < SHRT_MAX)
    {
      col = next_column (col, c);
      byte++;
    }
  *line = (struct indentation) {
    .beg = beg, .beg_byte = beg_byte, .text = beg + (byte - beg_byte),
    .text_byte = byte, .col = col, .blank_p = byte == ZV_BYTE || c == '\n'
  };
}

/* Return the number of guides left of column COL.  */

static int
indentation_depth (int col, int spacing)
{
  return col > 0 ? min ((col - 1) / spacing, MAX_GUIDES) : 0;
}

/* Return true if the text at BYTE starts with a comment character, or if it
   is a directive of the C preprocessor.  In Lisp, a number sign belongs to
   the expression after it.  */

static bool
comment_line_p (ptrdiff_t byte)
{
  int c = FETCH_BYTE (byte);
  /* The flag `p' of modify-syntax-entry.  */
  return ((c == '#' && SYNTAX (c) != Squote
	   && !(SYNTAX_WITH_FLAGS (c) & 1 << 20))
	  || c == ';'
	  || (c == '/' && byte + 1 < ZV_BYTE && FETCH_BYTE (byte + 1) == '/'));
}

/* Return true if a slash and an asterisk start a comment according to the
   syntax table.  */

static bool
star_comments_p (void)
{
  /* The flags `1' and `2' of modify-syntax-entry.  */
  return (SYNTAX_WITH_FLAGS ('/') & 1 << 16
	  && SYNTAX_WITH_FLAGS ('*') & 1 << 17);
}

/* If the text at BYTE starts a comment with a slash and an asterisk, return
   the position of its end.  Otherwise return BYTE.  */

static ptrdiff_t
end_of_comment (ptrdiff_t byte)
{
  ptrdiff_t end = min (ZV_BYTE, byte + MAX_COMMENT) - 1;

  if (byte >= end || FETCH_BYTE (byte) != '/' || FETCH_BYTE (byte + 1) != '*'
      || !star_comments_p ())
    return byte;
  for (byte += 2; byte < end; byte++)
    if (FETCH_BYTE (byte) == '*' && FETCH_BYTE (byte + 1) == '/')
      return byte + 2;
  return end + 1;
}

/* If a string according to the syntax table starts at BYTE and ends on the
   same line, return the position of its last character.  If there is a
   backslash before a quote, or in a Lisp character like ?\(, return the
   position of the character after the backslash.  Otherwise return BYTE.  */

static ptrdiff_t
end_of_quoted (ptrdiff_t byte)
{
  int quote = FETCH_BYTE (byte), c;

  if (quote == '\\')
    {
      c = byte + 1 < ZV_BYTE ? FETCH_BYTE (byte + 1) : '\n';
      return (c == '"' || c == '\'' || c == '`' || c == '\\'
	      || (c != '\n' && byte > BEGV_BYTE
		  && FETCH_BYTE (byte - 1) == '?' && SYNTAX ('?') == Ssymbol)
	      ? byte + 1 : byte);
    }
  if ((quote == '"' || quote == '\'' || quote == '`')
      && SYNTAX (quote) == Sstring)
    for (ptrdiff_t end = byte + 1;
	 end < ZV_BYTE && (c = FETCH_BYTE (end)) != '\n'; end++)
      {
	if (c == quote)
	  return end;
	if (c == '\\' && end + 1 < ZV_BYTE && FETCH_BYTE (end + 1) != '\n')
	  end++;
      }
  return byte;
}

static bool
closing_bracket_p (int c)
{
  return c == ')' || c == ']' || c == '}';
}

/* What a line leaves open: nothing, a brace or a square bracket at its end,
   which starts a block, a parenthesis at its end, or a bracket with text
   after it.  Text below is aligned with the last two.  A comment that ends
   on the same line does not count as text after a brace or a square
   bracket.  */
enum bracket { NO_BRACKET, BLOCK, HANGING, ALIGNED };

/* Return what the line whose text starts at BYTE leaves open, and store the
   last open bracket in *OPENER.  Brackets before CODE, where a comment at
   the start of the line ends, do not count.  */

static enum bracket
open_bracket (ptrdiff_t byte, ptrdiff_t code, int *opener)
{
  char open[MAX_LEVELS];
  int n = 0, last = 0, c;

  if (comment_line_p (byte))
    return NO_BRACKET;
  for (ptrdiff_t end = min (ZV_BYTE, byte + 1000);
       byte < end && (c = FETCH_BYTE (byte)) != '\n'; byte++)
    if (byte >= code && c != ' ' && c != '\t')
      {
	if (last == '{' || last == '[')
	  {
	    if (comment_line_p (byte))
	      break;
	    code = end_of_comment (byte);
	    if (code > byte)
	      continue;
	  }
	if (c == '(' || c == '[' || c == '{')
	  {
	    if (n < MAX_LEVELS)
	      open[n] = c;
	    n++;
	  }
	else if (closing_bracket_p (c) && n > 0)
	  n--;
	else
	  byte = end_of_quoted (byte);
	last = c;
      }
  if (n == 0)
    return NO_BRACKET;
  *opener = open[min (n, MAX_LEVELS) - 1];
  return (byte < code ? ALIGNED
	  : last == '{' || last == '[' ? BLOCK
	  : last == '(' ? HANGING : ALIGNED);
}

/* Set *NEXT to the first line after LINE that is not blank.  Value is
   false if there is none.  */

static bool
next_text_line (struct indentation *line, struct indentation *next)
{
  *next = *line;
  for (int i = 0; i < MAX_LINES; i++)
    {
      ptrdiff_t byte;
      ptrdiff_t beg = find_newline_no_quit (next->text, next->text_byte,
					    1, &byte);
      if (byte >= ZV_BYTE)
	break;
      scan_indentation (beg, byte, next);
      if (!next->blank_p)
	return true;
    }
  return false;
}

/* Set *OPENER to the indentation of the line with the last bracket that is
   open before LINE.  If there is none, set its column to -1.  LINE and
   OPENER can be the same.  */

static void
find_open_bracket (struct indentation *line, struct indentation *opener)
{
  ptrdiff_t byte = line->beg_byte;
  ptrdiff_t end = max (BEGV_BYTE, byte - MAX_BRACKET);
  int closed = 0;

  while (byte > end)
    {
      ptrdiff_t line_end = byte--;
      ptrdiff_t beg = find_newline_no_quit (BYTE_TO_CHAR (byte), byte,
					    -1, &byte);
      scan_indentation (beg, byte, opener);
      if (comment_line_p (opener->text_byte))
	continue;

      /* The brackets that the line leaves open, and those of lines above
	 that it closes.  */
      int open = 0, closing = 0;
      for (ptrdiff_t i = max (opener->text_byte, end); i < line_end; i++)
	{
	  int c = FETCH_BYTE (i);
	  if (c == '(' || c == '[' || c == '{')
	    open++;
	  else if (!closing_bracket_p (c))
	    i = end_of_quoted (i);
	  else if (open > 0)
	    open--;
	  else
	    closing++;
	}
      if (open > closed)
	return;
      closed += closing - open;
    }
  opener->col = -1;
}

/* Return true if LINE can be nested in a line above it, whose text starts in
   column COL.  If that is a comment, it ends at COMMENT_END; the lines of a
   comment are nested in its first line.  */

static bool
nested_p (struct indentation *line, int col, ptrdiff_t comment_end)
{
  return (col < line->col
	  || (col == line->col && comment_end > line->text_byte));
}

/* LINE is deeper than a line above it, whose text starts at BYTE in column
   COL, with a comment up to COMMENT_END.  Return true if LINE is not nested
   in that line, because both are in an open bracket, and that line is not
   deeper than the one with the bracket.  Examples are directives of the C
   preprocessor and the lines of a long string.  *OPENER is what the last
   call for LINE has set it to, or its column is -2.  */

static bool
interruption_p (struct indentation *line, int col, ptrdiff_t byte,
		ptrdiff_t comment_end, int spacing,
		struct indentation *opener)
{
  if (line->col - col <= spacing || comment_end > line->text_byte)
    return false;
  if (opener->col == -2)
    find_open_bracket (line, opener);
  /* LINE is not nested in deeper lines, and those below the other line do
     not matter.  An example is a line that starts with a closing bracket.  */
  for (int i = 0; (i < MAX_LEVELS && opener->col >= 0
		   && (opener->col > line->col || opener->text_byte > byte));
       i++)
    find_open_bracket (opener, opener);
  return col <= opener->col && opener->text_byte < byte;
}

/* LINE is nested in the line whose text starts at BYTE and whose code starts
   at CODE.  Return the bracket of that line that LINE is in, and store its
   character in *OPENER.  */

static enum bracket
bracket_around (struct indentation *line, ptrdiff_t byte, ptrdiff_t code,
		int *opener)
{
  enum bracket bracket = open_bracket (byte, code, opener);
  ptrdiff_t end = min (line->beg_byte, byte + MAX_BRACKET);
  bool first_line_p = true, comment_p = false;
  int open = 0;

  if (bracket == NO_BRACKET
      || (bracket == BLOCK && NILP (Vindent_guides_flat_brackets)))
    return bracket;
  /* See if the bracket is closed on a line between them, like that of the
     arguments of a function.  */
  for (byte = max (byte, code); byte < end; byte++)
    {
      int c = FETCH_BYTE (byte);
      if (c == '\n')
	{
	  first_line_p = false;
	  while (byte + 1 < end && (FETCH_BYTE (byte + 1) == ' '
				    || FETCH_BYTE (byte + 1) == '\t'))
	    byte++;
	  comment_p = byte + 1 < end && comment_line_p (byte + 1);
	}
      else if (comment_p)
	;
      else if (c == '(' || c == '[' || c == '{')
	open++;
      else if (closing_bracket_p (c) && open > 0 && --open == 0
	       && !first_line_p)
	return NO_BRACKET;
      else
	byte = end_of_quoted (byte);
    }
  return bracket;
}

/* Return true if the bracket C is one of `indent-guides-flat-brackets'.  */

static bool
flat_bracket_p (int c)
{
  Lisp_Object tail = Vindent_guides_flat_brackets;

  FOR_EACH_TAIL_SAFE (tail)
    if (EQ (XCAR (tail), make_fixnum (c)))
      return true;
  return false;
}

/* Add LINE, which is not blank, to LEVELS.  Those that it is not nested in
   go away.  Value is the number of guides of LINE.

   A line has as many guides as the depth of its indentation says, with
   two exceptions.  Text that is aligned with an open bracket of a line
   above is one level deeper than that line, however far to the right it
   is, and lines in a comment are not deeper than its first line.  If the
   bracket is a parenthesis at the end of the line, lines that are nested in
   that text have all guides again, so that there is one below its start.
   No line in one of `indent-guides-flat-brackets' has more guides than the
   text that is directly in that bracket.  */

static int
add_indent_level (struct indent_levels *levels, struct indentation *line,
		  int spacing)
{
  int depth = indentation_depth (line->col, spacing), excess = 0, own = 0;
  enum bracket bracket = NO_BRACKET;
  bool flat_p = false;
  int opener;
  struct indent_level *parent = NULL;

  while (levels->n > 0
	 && !nested_p (line, levels->v[levels->n - 1].col,
		       levels->v[levels->n - 1].text_end))
    levels->n--;
  if (levels->n > 0)
    {
      parent = &levels->v[levels->n - 1];
      excess = parent->excess;
      if (line->col - parent->col > spacing
	  || !NILP (Vindent_guides_flat_brackets))
	bracket = bracket_around (line, parent->text_byte,
				  parent->comment_end, &opener);
      if (bracket >= HANGING && line->col - parent->col > spacing)
	own = depth - indentation_depth (parent->col, spacing) - 1;
      flat_p = (parent->flat_p
		|| (bracket != NO_BRACKET && flat_bracket_p (opener)));
    }

  struct indent_level level = {
    .col = line->col, .text_byte = line->text_byte,
    .text_end = end_of_comment (line->text_byte),
    .count = max (0, depth - excess - own),
    .excess = bracket == ALIGNED ? excess + own : excess,
    .flat_p = flat_p, .skipped_p = line->skipped_p
  };
  if (flat_p)
    level.count = min (level.count, parent->count + !parent->flat_p);
  /* find_outer_levels does not look for the parents of other lines.  */
  if (parent && line->col > spacing && line->text_byte < parent->comment_end)
    {
      level.limit = parent->limit;
      level.count = min (level.count, level.limit);
      level.comment_end = parent->comment_end;
    }
  else
    {
      level.limit = level.count;
      level.comment_end = level.text_end;
    }

  levels->n = min (levels->n, MAX_LEVELS - 1);
  levels->v[levels->n++] = level;
  return level.count;
}

/* Set LEVELS to those that LINE is nested in.  They are now those of
   another line above it, or empty.  The search ends at one of them, or at a
   line that has no guides because it is at the first level or left of it.
   With `indent-guides-flat-brackets', that line can be in a bracket too.  */

static void
find_outer_levels (struct indent_levels *levels, struct indentation *line,
		   int spacing)
{
  struct indentation outer[MAX_LEVELS], opener = { .col = -2 };
  struct indentation *inner = line;
  ptrdiff_t beg = line->beg, beg_byte = line->beg_byte;
  int n = 0, known = levels->n;
  int first_col = NILP (Vindent_guides_flat_brackets) ? spacing : 0;

  levels->n = 0;
  for (int i = 0; (i < MAX_LINES && n < MAX_LEVELS && inner->col > first_col
		   && beg > BEGV); i++)
    {
      beg = find_newline_no_quit (beg - 1, beg_byte - 1, -1, &beg_byte);
      scan_indentation (beg, beg_byte, &outer[n]);
      if (outer[n].blank_p || outer[n].col > inner->col)
	continue;
      ptrdiff_t text_end = end_of_comment (outer[n].text_byte);
      if (!nested_p (inner, outer[n].col, text_end))
	;
      else if (interruption_p (inner, outer[n].col, outer[n].text_byte,
			       text_end, spacing, &opener))
	inner->skipped_p = true;
      else
	{
	  while (known > 0
		 && levels->v[known - 1].text_byte > outer[n].text_byte)
	    known--;
	  if (known > 0
	      && levels->v[known - 1].text_byte == outer[n].text_byte)
	    {
	      levels->n = known;
	      break;
	    }
	  inner = &outer[n++];
	  opener.col = -2;
	}
    }
  while (n > 0)
    add_indent_level (levels, &outer[--n], spacing);
}

/* Set LEVELS to those of the last line before LINE that is not blank.  If
   LAST is not -1, they are now those of the last such line up to the one
   that starts at LAST.  */

static void
update_indent_levels (struct indent_levels *levels, ptrdiff_t last,
		      struct indentation *line, int spacing)
{
  struct indentation above = *line;

  for (int i = 0; i < MAX_LINES && above.beg > BEGV; i++)
    {
      ptrdiff_t byte;
      ptrdiff_t beg = find_newline_no_quit (above.beg - 1, above.beg_byte - 1,
					    -1, &byte);
      if (beg == last)
	return;
      scan_indentation (beg, byte, &above);
      if (!above.blank_p)
	{
	  find_outer_levels (levels, &above, spacing);
	  add_indent_level (levels, &above, spacing);
	  return;
	}
    }
  levels->n = 0;
}

/* Add LINE, which is not blank, to LEVELS, which are those of the last line
   before it that is not blank.  Value is the number of guides of LINE.  */

static int
add_next_line (struct indent_levels *levels, struct indentation *line,
	       int spacing)
{
  struct indentation opener = { .col = -2 };
  bool skipped_p = false;
  int n = levels->n;

  while (n > 0 && !nested_p (line, levels->v[n - 1].col,
			     levels->v[n - 1].text_end))
    skipped_p |= levels->v[--n].skipped_p;
  /* LINE can be nested in one of the skipped lines.  */
  if (skipped_p
      || (n > 0 && interruption_p (line, levels->v[n - 1].col,
				   levels->v[n - 1].text_byte,
				   levels->v[n - 1].text_end, spacing,
				   &opener)))
    find_outer_levels (levels, line, spacing);
  return add_indent_level (levels, line, spacing);
}

/* Return true if the text at BYTE is invisible.  */

static bool
invisible_text_p (ptrdiff_t byte)
{
  return !NILP (Finvisible_p (make_fixnum (BYTE_TO_CHAR (byte))));
}

/* Return the number of guides of the last visible line in LEVELS.  */

static int
visible_depth (struct indent_levels *levels)
{
  for (int i = levels->n - 1; i >= 0; i--)
    if (!invisible_text_p (levels->v[i].text_byte))
      return levels->v[i].count;
  return 0;
}


/***********************************************************************
			   Marks on glyphs
 ***********************************************************************/

/* Return the row at VPOS that W has after the current redisplay, or NULL if
   there is none or it is not part of the text.  */

static struct glyph_row *
new_row (struct window *w, int vpos)
{
  struct glyph_row *row = MATRIX_ROW (w->desired_matrix, vpos);
  if (!row->enabled_p)
    row = MATRIX_ROW (w->current_matrix, vpos);
  return row->enabled_p && !row->mode_line_p ? row : NULL;
}

/* Return the row at VPOS like new_row, but only if it displays text.  */

static struct glyph_row *
displayed_row (struct window *w, int vpos)
{
  struct glyph_row *row = new_row (w, vpos);
  return row && MATRIX_ROW_DISPLAYS_TEXT_P (row) ? row : NULL;
}

/* Return the number of rows that W has after the current redisplay.  Its
   matrices can have others below them.  */

static int
count_rows (struct window *w)
{
  int nrows = w->current_matrix->nrows, bottom = window_text_bottom_y (w);

  for (int vpos = 0; vpos < nrows; vpos++)
    {
      struct glyph_row *row = new_row (w, vpos);
      if (row && MATRIX_ROW_BOTTOM_Y (row) >= bottom)
	return vpos + (row->y < bottom);
    }
  return nrows;
}

/* Set *LINE to the indentation of the line that ROW displays.  */

static void
row_indentation (struct glyph_row *row, struct indentation *line)
{
  struct glyph *g = row->glyphs[TEXT_AREA];
  struct glyph *end = g + row->used[TEXT_AREA];

  while (g < end && !(BUFFERP (g->object) && !g->avoid_cursor_p))
    g++;
  /* An empty line has only its newline, which is before the end.  */
  ptrdiff_t pos = (g < end ? g->charpos
		   : max (MATRIX_ROW_START_CHARPOS (row),
			  CHARPOS (row->maxpos) - !row->ends_at_zv_p));
  pos = clip_to_bounds (BEGV, pos, ZV);
  ptrdiff_t byte = CHAR_TO_BYTE (pos);
  if (pos > BEGV && FETCH_BYTE (byte - 1) != '\n')
    pos = find_newline_no_quit (pos, byte, -1, &byte);
  scan_indentation (pos, byte, line);
}

/* Return the first glyph of ROW after the line number and the sign for
   truncation on the left.  Set *X to its pixel position.  */

static struct glyph *
skip_line_number (struct glyph_row *row, int *x)
{
  struct glyph *beg = row->glyphs[TEXT_AREA], *g = beg;

  *x = row->x;
  for (struct glyph *end = g + row->used[TEXT_AREA];
       (g < end && NILP (g->object) && g->charpos == -1
	&& (g->avoid_cursor_p || (g == beg && row->truncated_on_left_p)));
       g++)
    *x += g->pixel_width;
  return g;
}

/* Return the end of the blanks at the start of the wrap prefix of ROW,
   which is a continuation line.  G is its first glyph after the line
   number.  */

static struct glyph *
blank_prefix_end (struct glyph_row *row, struct glyph *g)
{
  struct glyph *end = row->glyphs[TEXT_AREA] + row->used[TEXT_AREA];

  while (g < end && g->avoid_cursor_p
	 && (g->type == STRETCH_GLYPH
	     || (g->type == CHAR_GLYPH && g->u.ch == ' ')))
    g++;
  return g;
}

/* Remove the marks from the glyphs of ROW.  */

static void
clear_marks (struct window *w, struct glyph_row *row)
{
  struct glyph *g = row->glyphs[TEXT_AREA];

  for (struct glyph *end = g + row->used[TEXT_AREA]; g < end; g++)
    if (g->indent_guide_p)
      {
	if (!FRAME_WINDOW_P (XFRAME (w->frame)))
	  {
	    g->u.ch = ' ';
	    g->face_id = g->slice.blank.face_id;
	  }
	g->indent_guide_p = false;
	memset (&g->slice, 0, sizeof g->slice);
      }
}

/* Return the realized face named NAME in W, or the default face if there is
   none.  */

static struct face *
named_face (struct window *w, Lisp_Object name)
{
  struct frame *f = XFRAME (w->frame);
  int id = lookup_named_face (w, f, name, false);
  struct face *face = FACE_FROM_ID_OR_NULL (f, id);
  return face ? face : FACE_FROM_ID (f, DEFAULT_FACE_ID);
}

/* Mark glyph G of window M->w with N guides, the first of which has the
   number K, counted from 1, and is X pixels from the left of G.  They are
   STEP pixels apart.  */

static void
mark_glyph (struct guide_marks *m, struct glyph *g, int k, int n, int x,
	    int step)
{
  struct window *w = m->w;
  int ncolors = w->indent_guides.ncolors;
  int color = ncolors > 0 ? (k - 1) % ncolors : 0;
  int current = m->current >= k && m->current < k + n ? m->current - k + 1 : 0;
  int outside = clip_to_bounds (0, m->outside - k + 1, n);

  if (FRAME_WINDOW_P (XFRAME (w->frame)))
    {
      if (g->type != CHAR_GLYPH && g->type != STRETCH_GLYPH)
	return;
      g->slice.guides.x = x;
      g->slice.guides.step = min (step, SHRT_MAX);
      g->slice.guides.count = n;
      g->slice.guides.outside = outside;
      g->slice.guides.current = current;
      g->slice.guides.look = w->indent_guides.look;
      g->slice.guides.color = color;
    }
  else
    {
      Lisp_Object face = (outside ? Qindent_guide_outside
			  : current ? Qindent_guide_current : Qindent_guide);
      if (g->type != CHAR_GLYPH || g->u.ch != ' ')
	return;
      memset (&g->slice, 0, sizeof g->slice);
      g->slice.blank.face_id = g->face_id;
      g->u.ch = w->indent_guides.character;
      if (ncolors > 0 && !outside && !current)
	{
	  struct frame *f = XFRAME (w->frame);
	  face = Fnth (make_fixnum (color), Vindent_guides_depth_faces);
	  g->face_id
	    = lookup_face_with_color (f, g->face_id, LFACE_FOREGROUND_INDEX,
				      named_face (w, face)->lface
				      [LFACE_FOREGROUND_INDEX]);
	}
      else
	g->face_id = merge_faces (w, face, 0, g->face_id);
    }
  g->indent_guide_p = true;
}

/* Mark the glyphs from G to END that show guides.  G is at the pixel
   position X.  These glyphs show the columns from COL to END_COL, where
   COL is at the position COL_X and COLS columns are WIDTH pixels wide.  */

static void
mark_glyphs (struct guide_marks *m, struct glyph *g, struct glyph *end,
	     int x, int col, int end_col, int col_x, int width, int cols)
{
  int spacing = m->spacing;
  int k = max (m->hidden + 1, (col + spacing - 1) / spacing);

  for (; g < end; x += g->pixel_width, g++)
    {
      int first = 0, n = 0, first_x = 0;
      for (; k <= m->count && k * spacing < end_col; k++)
	{
	  int guide_x = col_x + (k * spacing - col) * width / cols - x;
	  if (guide_x >= g->pixel_width)
	    break;
	  if (guide_x >= 0 && n++ == 0)
	    first = k, first_x = guide_x;
	}
      if (n > 0)
	mark_glyph (m, g, first, n, first_x, spacing * width / cols);
    }
}

/* Return the width of a column of blanks in W.  */

static int
blank_width (struct window *w)
{
#ifdef HAVE_WINDOW_SYSTEM
  struct frame *f = XFRAME (w->frame);
  if (FRAME_WINDOW_P (f))
    {
      struct face *face
	= FACE_FROM_ID (f, lookup_basic_face (w, f, DEFAULT_FACE_ID));
      struct font *font = face->font ? face->font : FRAME_FONT (f);
      return max (1, font->space_width);
    }
#endif
  return 1;
}

/* Add blanks to ROW of window W, whose glyphs end at the pixel position
   X, so that they reach the position END_X.  Value is the first new
   glyph.  */

static struct glyph *
append_blanks (struct window *w, struct glyph_row *row, int x, int end_x)
{
  struct frame *f = XFRAME (w->frame);
  struct glyph *g = row->glyphs[TEXT_AREA] + row->used[TEXT_AREA];
  struct glyph *end = row->glyphs[TEXT_AREA + 1];
  int right = window_box_width (w, TEXT_AREA);

  /* There is the continuation glyph at the edge of other rows.  */
  if (WINDOW_RIGHT_FRINGE_WIDTH (w) == 0)
    right -= FRAME_COLUMN_WIDTH (f);
  if (x >= right)
    return g;

  int face_id = lookup_basic_face (w, f, DEFAULT_FACE_ID);
  if (!FRAME_WINDOW_P (f))
    for (struct glyph *p = g; p < end && x < min (end_x, right); p++, x++)
      {
	*p = space_glyph;
	p->frame = f;
	p->face_id = face_id;
	row->used[TEXT_AREA]++;
	row->pixel_width++;
      }
  else if (g < end)
    {
      *g = (struct glyph) {
	.type = STRETCH_GLYPH, .object = Qnil, .frame = f,
	.pixel_width = right - x, .ascent = row->ascent,
	.descent = row->height - row->ascent, .avoid_cursor_p = true,
	.face_id = face_id, .font_type = FONT_TYPE_UNKNOWN,
	.u.stretch = { .ascent = row->ascent, .height = row->height }
      };
      row->used[TEXT_AREA]++;
      row->pixel_width += g->pixel_width;
      row->fill_line_p = true;
    }
  return g;
}

/* Return true if ROW starts after the indentation of LINE.  */

static bool
after_indentation_p (struct glyph_row *row, struct indentation *line)
{
  return (!line->blank_p && line->text > line->beg
	  && MATRIX_ROW_START_CHARPOS (row) >= line->text);
}

/* Mark the glyphs of ROW, which displays LINE, that show guides.  */

static void
mark_row (struct guide_marks *m, struct glyph_row *row,
	  struct indentation *line)
{
  struct window *w = m->w;
  bool tty_p = !FRAME_WINDOW_P (XFRAME (w->frame));
  bool string_p = false, first_p = true;
  ptrdiff_t pos = line->beg, byte = line->beg_byte;
  int x, col = 0, end_col = 0;
  struct glyph *g = skip_line_number (row, &x);
  struct glyph *end = row->glyphs[TEXT_AREA] + row->used[TEXT_AREA];

  if (row->reversed_p)
    return;

  /* On a text terminal, a character next to another window can become its
     border.  */
  if (tty_p && end == row->glyphs[LAST_AREA] && !WINDOW_RIGHTMOST_P (w))
    end--;

  if (after_indentation_p (row, line))
    {
      mark_glyphs (m, g, min (end, blank_prefix_end (row, g)), x, 0, INT_MAX,
		   x, blank_width (w), 1);
      return;
    }

  while (g < end && !NILP (g->object))
    {
      if (!BUFFERP (g->object) || g->avoid_cursor_p)
	{
	  /* A string, or a line prefix.  */
	  string_p |= !g->avoid_cursor_p;
	  if (string_p && line->blank_p && end_col == line->col)
	    break;
	  x += g++->pixel_width;
	  continue;
	}

      ptrdiff_t charpos = g->charpos;
      if (charpos >= line->text && line->blank_p)
	break;
      if (charpos < pos || charpos >= line->text)
	return;
      for (; pos < charpos; pos++, byte++)
	col = next_column (col, FETCH_BYTE (byte));

      /* A tab can consist of several glyphs.  */
      struct glyph *next = g;
      int width = 0;
      end_col = next_column (col, FETCH_BYTE (byte));
      for (; (next < end && BUFFERP (next->object)
	      && next->charpos == charpos); next++)
	width += next->pixel_width;

      /* The edges of the window can cut off a part of a tab.  */
      int cols = end_col - col, hidden = 0;
      if (cols > 1)
	{
	  int full_width = max (width, cols * blank_width (w));
	  if (first_p
	      && (w->hscroll > 0 || row->continuation_lines_width > 0))
	    hidden = full_width - width;
	  width = full_width;
	}
      mark_glyphs (m, g, next, x, col, end_col, x - hidden, width, cols);
      for (; g < next; g++)
	x += g->pixel_width;
      first_p = false;
    }

  /* The guides of a blank line continue after its end, up to the text of a
     string that is displayed there, and after it.  The string cannot have
     several lines or be partly scrolled out of the window.  */
  if (line->blank_p && CHARPOS (row->start.string_pos) < 0
      && !(string_p && (end_col != line->col
			|| row->ends_in_newline_from_string_p
			|| (first_p && row->truncated_on_left_p))))
    {
      int col_x = x - row->hscroll_gap;
      int width = blank_width (w);
      int last_x = col_x + (m->count * m->spacing - line->col) * width;

      bool text_p = false;
      for (; g < end; x += g->pixel_width, g++)
	if (g->type != STRETCH_GLYPH
	    && !(g->type == CHAR_GLYPH && g->u.ch == ' '))
	  text_p = true;
	else if (!text_p || !STRINGP (g->object))
	  mark_glyphs (m, g, g + 1, x, line->col, INT_MAX, col_x, width, 1);
      if (last_x >= x)
	{
	  g = append_blanks (w, row, x, last_x + 1);
	  end = row->glyphs[TEXT_AREA] + row->used[TEXT_AREA];
	  mark_glyphs (m, g, end, x, line->col, INT_MAX, col_x, width, 1);
	}
    }
}


/***********************************************************************
			   Look and drawing
 ***********************************************************************/

#ifdef HAVE_WINDOW_SYSTEM

/* Set the RGB values of the NCOLORS colors in COLORS from their pixel
   values on frame F.  */

static void
query_pixels (struct frame *f, Emacs_Color *colors, int ncolors)
{
#if defined (HAVE_X_WINDOWS) || defined (HAVE_NTGUI) || defined (HAVE_PGTK) \
  || defined (HAVE_ANDROID)
  FRAME_TERMINAL (f)->query_colors (f, colors, ncolors);
#else
  for (int i = 0; i < ncolors; i++)
    {
      colors[i].red = (colors[i].pixel >> 16 & 0xff) * 0x101;
      colors[i].green = (colors[i].pixel >> 8 & 0xff) * 0x101;
      colors[i].blue = (colors[i].pixel & 0xff) * 0x101;
    }
#endif
}

/* Set *COLOR to PERCENT percent of A and the rest of B.  */

static void
blend_colors (Emacs_Color *color, Emacs_Color *a, Emacs_Color *b, int percent)
{
  color->red = (a->red * percent + b->red * (100 - percent)) / 100;
  color->green = (a->green * percent + b->green * (100 - percent)) / 100;
  color->blue = (a->blue * percent + b->blue * (100 - percent)) / 100;
}

/* Return the ID of a face on frame F with the background COLOR.  */

static int
guide_face (struct frame *f, Emacs_Color *color)
{
  char name[sizeof "#rrrrggggbbbb"];

  sprintf (name, "#%04x%04x%04x", color->red, color->green, color->blue);
  return lookup_face_with_color (f, DEFAULT_FACE_ID, LFACE_BACKGROUND_INDEX,
				 build_string (name));
}

/* Indices of the member `source' of struct indent_guides.  */
enum { FG, BG, HIGHLIGHT, GUIDE, DEPTH = GUIDE + 3 };

/* Return true if the user has set the color of guides of the kind KIND in
   the window with IG on frame F.  The color of ordinary guides has no effect
   if it depends on the depth.  */

static bool
color_set_p (struct frame *f, struct indent_guides *ig, int kind)
{
  return (ig->source[GUIDE + kind]
	  != FACE_FROM_ID (f, DEFAULT_FACE_ID)->background
	  && !(kind == ORDINARY && ig->ncolors > 0));
}

/* How much of the color in `indent-guides-depth-faces' the guides of each
   kind have, in percent.  The rest is the background.  */
static int const depth_color_percent[]
  = { [ORDINARY] = 50, [CURRENT] = 100, [OUTSIDE] = 20 };

/* Compute the faces of the guides in W.  A guide has the background color
   of its face.  If the face specifies none, the color comes from the
   `highlight' face and the default face, or from the NCOLORS first faces in
   `indent-guides-depth-faces'.  Value is true if they changed.  */

static bool
update_guide_faces (struct window *w, int ncolors)
{
  struct indent_guides *ig = &w->indent_guides;
  struct frame *f = XFRAME (w->frame);
  struct face *def
    = FACE_FROM_ID (f, lookup_basic_face (w, f, DEFAULT_FACE_ID));
  unsigned long source[countof (ig->source)]
    = { def->foreground, def->background,
	named_face (w, Qhighlight)->background,
	named_face (w, Qindent_guide)->background,
	named_face (w, Qindent_guide_current)->background,
	named_face (w, Qindent_guide_outside)->background };
  Lisp_Object names = Vindent_guides_depth_faces;
  for (int i = 0; i < ncolors; i++, names = XCDR (names))
    source[DEPTH + i] = named_face (w, XCAR (names))->foreground;

  bool valid_p = (ig->ncolors == ncolors
		  && memcmp (source, ig->source, sizeof source) == 0);
  for (int kind = 0; kind < countof (ig->looks); kind++)
    for (int i = 0; i < max (ncolors, 1); i++)
      {
	struct guide_look *look = &ig->looks[kind][i];
	struct face *face = FACE_FROM_ID_OR_NULL (f, look->face_id);
	valid_p &= face && face->background == look->color;
      }
  if (valid_p)
    return false;

  Emacs_Color from[countof (source)];
  unsigned long unspecified = FACE_FROM_ID (f, DEFAULT_FACE_ID)->background;
  for (int i = 0; i < countof (source); i++)
    from[i].pixel = source[i];
  query_pixels (f, from, countof (from));
  memcpy (ig->source, source, sizeof source);
  ig->ncolors = ncolors;

  for (int i = 0; i < max (ncolors, 1); i++)
    {
      Emacs_Color colors[countof (ig->looks)];
      if (color_set_p (f, ig, ORDINARY))
	colors[ORDINARY] = from[GUIDE + ORDINARY];
      else if (source[HIGHLIGHT] == unspecified)
	blend_colors (&colors[ORDINARY], &from[FG], &from[BG], 20);
      else
	blend_colors (&colors[ORDINARY], &from[HIGHLIGHT], &from[BG], 60);
      blend_colors (&colors[CURRENT], &from[FG], &colors[ORDINARY], 20);
      blend_colors (&colors[OUTSIDE], &colors[ORDINARY], &from[BG], 40);

      for (int kind = 0; kind < countof (colors); kind++)
	{
	  struct guide_look *look = &ig->looks[kind][i];
	  if (color_set_p (f, ig, kind))
	    colors[kind] = from[GUIDE + kind];
	  else if (ncolors > 0)
	    blend_colors (&colors[kind], &from[DEPTH + i], &from[BG],
			  depth_color_percent[kind]);
	  look->face_id = guide_face (f, &colors[kind]);
	  look->color = FACE_FROM_ID (f, look->face_id)->background;
	  look->other_face_id = -1;
	}
    }
  return true;
}

/* Move COLOR by as much as TO is from FROM, or in the other direction if
   there is more space.  */

static void
shift_color (Emacs_Color *color, Emacs_Color *from, Emacs_Color *to)
{
  int c[] = { color->red, color->green, color->blue };
  int d[] = { to->red - from->red, to->green - from->green,
	      to->blue - from->blue };
  int moved[2][3], distance[2] = { 0, 0 };

  for (int i = 0; i < 2; i++)
    for (int k = 0; k < 3; k++)
      {
	moved[i][k] = clip_to_bounds (0, i == 0 ? c[k] + d[k] : c[k] - d[k],
				      0xffff);
	distance[i] += eabs (moved[i][k] - c[k]);
      }
  int *best = moved[distance[0] < distance[1]];
  color->red = best[0];
  color->green = best[1];
  color->blue = best[2];
}

/* Return the face of a guide of the kind KIND with the color number I on
   the glyph G in W.  Unless the user has set the color, it contrasts with
   the background of G as much as the color of the guide does with that of
   the default face, or it is a mix of that background and the color of the
   depth.  */

static struct face *
face_on_glyph (struct window *w, struct glyph *g, int kind, int i)
{
  struct indent_guides *ig = &w->indent_guides;
  struct guide_look *look = &ig->looks[kind][i];
  struct frame *f = XFRAME (w->frame);
  struct face *under = FACE_FROM_ID_OR_NULL (f, g->face_id);
  struct face *face = FACE_FROM_ID_OR_NULL (f, look->face_id);

  if (!face || !under || under->background == ig->source[BG]
      || color_set_p (f, ig, kind))
    return face;

  face = FACE_FROM_ID_OR_NULL (f, look->other_face_id);
  if (!face || face->background != look->other_color
      || under->background != look->other_background)
    {
      Emacs_Color c[] = { { .pixel = under->background },
			  { .pixel = ig->source[BG] },
			  { .pixel = (ig->ncolors > 0 ? ig->source[DEPTH + i]
				      : look->color) } };
      query_pixels (f, c, countof (c));
      if (ig->ncolors > 0)
	blend_colors (&c[0], &c[2], &c[0], depth_color_percent[kind]);
      else
	shift_color (&c[0], &c[1], &c[2]);
      look->other_background = under->background;
      look->other_face_id = guide_face (f, &c[0]);
      face = FACE_FROM_ID (f, look->other_face_id);
      look->other_color = face->background;
    }
  return face;
}

/* Draw the guides on the glyphs from START to END of ROW in W.
   If CURSOR_P, a filled box cursor is on these glyphs.  */

void
draw_indent_guides (struct window *w, struct glyph_row *row, int start,
		    int end, bool cursor_p)
{
  struct indent_guides *ig = &w->indent_guides;
  struct frame *f = XFRAME (w->frame);
  int left = window_box_left (w, TEXT_AREA);
  int right = left + window_box_width (w, TEXT_AREA);
  int y = WINDOW_TO_FRAME_PIXEL_Y (w, row->y);
  int top = WINDOW_TO_FRAME_PIXEL_Y (w, max (row->y,
					     WINDOW_TAB_LINE_HEIGHT (w)
					     + WINDOW_HEADER_LINE_HEIGHT (w)));
  int bottom = top + row->visible_height;
  int glyph_x = left + row->x;
  struct glyph *g = row->glyphs[TEXT_AREA];

  for (int i = 0; i < end; glyph_x += g->pixel_width, g++, i++)
    {
      if (i < start || !g->indent_guide_p)
	continue;

      /* The cursor covers the start of a stretch glyph.  */
      int hidden = (!cursor_p ? 0
		    : g->type == STRETCH_GLYPH && !x_stretch_cursor_p
		    ? FRAME_COLUMN_WIDTH (f) : g->pixel_width);

      for (int k = 0; k < g->slice.guides.count; k++)
	{
	  int kind = (k < g->slice.guides.outside ? OUTSIDE
		      : k + 1 == g->slice.guides.current ? CURRENT : ORDINARY);
	  int color = (g->slice.guides.color + k) % max (ig->ncolors, 1);
	  int offset = g->slice.guides.x + k * g->slice.guides.step;
	  /* Stay inside of the glyph, which can be redrawn alone.  */
	  int guide_x = glyph_x + max (0, min (offset + ig->offset,
					       g->pixel_width - ig->width));
	  int x = max (left, guide_x);
	  struct draw_fringe_bitmap_params p
	    = { .bx = x,
		.nx = min (guide_x + ig->width, right) - x,
		.face = face_on_glyph (w, g, kind, color) };

	  if (offset < hidden || p.nx <= 0 || !p.face)
	    continue;
	  prepare_face_for_display (f, p.face);

	  /* A dashed guide has three dashes in a row.  */
	  int dashes = ig->dashed && kind != CURRENT ? 3 : 1;
	  for (int j = 0; j < dashes; j++)
	    {
	      int beg = y, end = y + row->height;
	      if (dashes > 1)
		{
		  beg = y + row->height * (2 * j + 1) / (2 * dashes);
		  end = y + row->height * (2 * j + 2) / (2 * dashes);
		}
	      p.by = p.y = max (beg, top);
	      p.ny = min (end, bottom) - p.by;
	      p.x = p.bx;
	      if (p.ny > 0)
		FRAME_RIF (f)->draw_fringe_bitmap (w, row, &p);
	    }
	}
    }
}

#endif	/* HAVE_WINDOW_SYSTEM */

/* Bring the look of the guides in W up to date.  */

static void
update_look (struct window *w, int spacing)
{
  struct indent_guides *ig = &w->indent_guides;
  Lisp_Object faces = Vindent_guides_depth_faces;
  bool changed_p = false;
  int ncolors = 0;

  for (; CONSP (faces) && ncolors < MAX_GUIDE_COLORS; faces = XCDR (faces))
    ncolors++;

#ifdef HAVE_WINDOW_SYSTEM
  if (FRAME_WINDOW_P (XFRAME (w->frame)))
    {
      int width = blank_width (w);
      int offset = (width + 5) / 10;
      width = max (1, (width + 2) / 4);
      changed_p = (update_guide_faces (w, ncolors) || ig->offset != offset
		   || ig->width != width
		   || ig->dashed != indent_guides_dashed);
      ig->offset = offset;
      ig->width = width;
      ig->dashed = indent_guides_dashed;
    }
#endif
  int character = '|';
  if (CHARACTERP (Vindent_guides_character)
      && CHARACTER_WIDTH (XFIXNAT (Vindent_guides_character)) == 1)
    character = XFIXNAT (Vindent_guides_character);
  changed_p |= (ig->spacing != spacing || ig->character != character
		|| ig->ncolors != ncolors
		|| ig->scope_only != indent_guides_scope_only);
  ig->spacing = spacing;
  ig->character = character;
  ig->ncolors = ncolors;
  ig->scope_only = indent_guides_scope_only;
  ig->look += changed_p;
}


/***********************************************************************
			       Update
 ***********************************************************************/

/* Set the scope of W for LINE, which is that of point.  */

static void
update_scope (struct window *w, struct indentation *line)
{
  struct indent_guides *ig = &w->indent_guides;

  if (ig->scope_buffer == current_buffer && ig->scope_modiff == CHARS_MODIFF
      && ig->scope_line == line->beg
      && ig->scope_begv == BEGV && ig->scope_zv == ZV
      && !current_buffer->prevent_redisplay_optimizations_p)
    return;

  specpdl_ref count = SPECPDL_INDEX ();
  record_unwind_current_buffer ();
  Lisp_Object scope = safe_calln (Vindent_guides_scope_function,
				  make_fixnum (line->text));
  unbind_to (count, Qnil);

  ig->scope_buffer = current_buffer;
  ig->scope_modiff = CHARS_MODIFF;
  ig->scope_line = line->beg;
  ig->scope_begv = BEGV;
  ig->scope_zv = ZV;
  ig->scope_beg = BEGV;
  ig->scope_end = 0;
  if (CONSP (scope) && FIXNUMP (XCAR (scope)) && FIXNUMP (XCDR (scope)))
    {
      ig->scope_beg = clip_to_bounds (0, XFIXNUM (XCAR (scope)), ZV);
      ig->scope_end = clip_to_bounds (BEGV, XFIXNUM (XCDR (scope)), ZV);
    }
}

/* Show the indent guides of the current buffer in W, whose rows are laid
   out.  Point is that of W.  */

void
update_indent_guides (struct window *w)
{
  struct indent_guides *ig = &w->indent_guides;
  struct frame *f = XFRAME (w->frame);
  int spacing = 0;

  if (RANGED_FIXNUMP (1, Vindent_guides, SHRT_MAX)
      && !MINI_WINDOW_P (w) && !w->pseudo_window_p
      && !current_buffer->long_line_optimizations_p)
    spacing = XFIXNUM (Vindent_guides);

  /* If the window had guides, they must go away.  */
  if (spacing == 0 && ig->spacing == 0)
    return;

  struct glyph_row *row;
  struct indentation line;
  ptrdiff_t point_line = -1;
  int scope_depth = 0;

  if (0 <= w->cursor.vpos && w->cursor.vpos < count_rows (w)
      && (row = displayed_row (w, w->cursor.vpos)))
    {
      row_indentation (row, &line);
      point_line = line.beg;
    }

  /* Call Lisp before anything that it could invalidate.  */
  bool scope_p = spacing > 0 && !NILP (Vindent_guides_scope_function);
  bool hide_p = scope_p && indent_guides_scope_only;
  scope_p &= point_line >= 0;
  if (scope_p)
    {
      update_scope (w, &line);
      if (f->fonts_changed
	  || !WINDOW_LIVE_P (make_lisp_ptr (w, Lisp_Vectorlike)))
	return;
      scope_p = ig->scope_end > 0;
    }
  else
    ig->scope_buffer = NULL;
  /* If the scope starts before the accessible portion of the buffer, no
     guides are known to be around it.  */
  if (scope_p && ig->scope_beg >= BEGV)
    {
      ptrdiff_t byte = CHAR_TO_BYTE (ig->scope_beg), beg;
      beg = find_newline_no_quit (ig->scope_beg, byte, -1, &byte);
      scan_indentation (beg, byte, &line);
      ig->scope_beg = beg;
      if (!line.blank_p && line.col > spacing)
	{
	  struct indent_levels levels = { 0 };
	  find_outer_levels (&levels, &line, spacing);
	  scope_depth = add_indent_level (&levels, &line, spacing);
	}
    }

  if (spacing > 0)
    update_look (w, spacing);
  else
    ig->spacing = 0;

  USE_SAFE_ALLOCA;
  int nrows = count_rows (w);
  struct row_guides *rows;
  SAFE_NALLOCA (rows, 1, nrows);
  int n = 0, current = 0, point_row = 0;
  struct indent_levels levels = { 0 };
  struct indentation next = { 0 };
  int next_count = 0;
  bool opens_block_p = false;

  /* Find the number of guides of each row, and the current one.  */
  for (int vpos = 0; vpos < nrows; vpos++)
    {
      row = displayed_row (w, vpos);
      if (!row)
	continue;

      struct row_guides *r = &rows[n++];
      r->vpos = vpos;
      r->count = 0;
      if (spacing > 0)
	{
	  row_indentation (row, &r->line);
	  if (n > 1 && r[-1].line.beg == r->line.beg)
	    r->count = r[-1].count;
	  else
	    {
	      update_indent_levels (&levels, n > 1 ? r[-1].line.beg : -1,
				    &r->line, spacing);

	      bool point_p = r->line.beg == point_line;
	      int above = 0, below = 0;
	      if (r->line.blank_p || point_p)
		above = visible_depth (&levels);
	      if (!r->line.blank_p)
		r->count = add_next_line (&levels, &r->line, spacing);
	      if (r->line.blank_p || point_p)
		{
		  if (next.beg <= r->line.beg)
		    {
		      next_count = 0;
		      if (!next_text_line (&r->line, &next))
			next.col = 0;
		      else if (!invisible_text_p (next.text_byte))
			{
			  struct indent_levels next_levels = levels;
			  next_count = add_next_line (&next_levels, &next,
						      spacing);
			}
		    }
		  below = next_count;
		}
	      if (r->line.blank_p)
		{
		  /* The indentation of a blank line is what the user
		     has typed so far.  */
		  r->count = min (indentation_depth (r->line.col, spacing),
				  above + 1);
		  if (next.col > 0)
		    r->count = max (r->count, max (above, below));
		}

	      if (point_p)
		{
		  current = r->count;
		  point_row = n - 1;
		  /* On a line that opens or closes a block, the current
		     guide is that of the block.  */
		  opens_block_p = below > current;
		  if (!r->line.blank_p
		      && r->line.col == (current + 1) * spacing
		      && (opens_block_p || above > current))
		    current++;
		}
	    }
	}
    }

  /* Find the rows that show the current guide.  */
  int first = 0, last = n - 1;
  if (NILP (Vindent_guides_highlight))
    current = 0;
  else if (EQ (Vindent_guides_highlight, Qblock) && current > 0)
    {
      first = point_row;
      if (rows[first].count >= current)
	;
      else if (opens_block_p)
	while (first < n && rows[first].line.beg == point_line)
	  first++;
      else
	first--;
      last = first;
      while (first > 0 && rows[first - 1].count >= current)
	first--;
      while (last < n - 1 && rows[last + 1].count >= current)
	last++;
    }

  /* Mark the rows whose guides have changed.  */
  for (int i = 0; i < n; i++)
    {
      struct row_guides *r = &rows[i];
      struct guide_marks m = { .w = w, .spacing = spacing, .count = r->count };

      row = displayed_row (w, r->vpos);
      /* A row that starts after the indentation can only show guides in
	 its prefix.  */
      if (m.count > 0 && after_indentation_p (row, &r->line))
	{
	  int x;
	  struct glyph *g = skip_line_number (row, &x);
	  Lisp_Object window = make_lisp_ptr (w, Lisp_Vectorlike);
	  if (g == blank_prefix_end (row, g) || !NILP (Vline_prefix)
	      || !NILP (Fget_char_property (make_fixnum (r->line.beg),
					    Qline_prefix, window)))
	    m.count = 0;
	}
      if (scope_p)
	m.outside = (ig->scope_beg <= r->line.beg
		     && r->line.beg < ig->scope_end
		     ? min (scope_depth, m.count) : m.count);
      else if (hide_p)
	m.outside = m.count;
      if (hide_p)
	{
	  m.hidden = m.outside;
	  if (m.hidden == m.count)
	    m.count = m.outside = 0;
	}
      if (first <= i && i <= last && m.outside < current
	  && current <= m.count)
	m.current = current;

      unsigned guides = (m.count == 0 ? 0
			 : (m.count | m.outside << 8 | m.current << 16
			    | (unsigned) ig->look << 24));
      if (row->indent_guides == guides)
	continue;
      if (row == MATRIX_ROW (w->current_matrix, r->vpos))
	row = copy_current_row (w, r->vpos);
      if (row->indent_guides)
	clear_marks (w, row);
      if (guides)
	mark_row (&m, row, &r->line);
      row->indent_guides = guides;
      row->hash = row_hash (row);
    }
  SAFE_FREE ();
}

DEFUN ("indent-guides--displayed", Findent_guides__displayed,
       Sindent_guides__displayed, 0, 1, 0,
       doc: /* Return the indent guides that WINDOW displays.
Value is a list with an element (VPOS OUTSIDE CURRENT X...) for each screen
line with guides.  OUTSIDE is how many of them are outside of the scope,
CURRENT is the number of the current one, or 0, and each X is the position
of a visible guide in pixels, relative to the text area.  If
`indent-guides-scope-only' hides the ones outside, there is no X for them.
WINDOW nil means the selected window.  */)
  (Lisp_Object window)
{
  struct window *w = decode_live_window (window);
  bool tty_p = !FRAME_WINDOW_P (XFRAME (w->frame));
  Lisp_Object result = Qnil;

  for (int vpos = count_rows (w) - 1; vpos >= 0; vpos--)
    {
      struct glyph_row *row = displayed_row (w, vpos);
      if (!row || !row->indent_guides)
	continue;

      Lisp_Object guides = Qnil;
      int x = row->x;
      struct glyph *g = row->glyphs[TEXT_AREA];
      for (struct glyph *end = g + row->used[TEXT_AREA]; g < end;
	   x += g->pixel_width, g++)
	if (g->indent_guide_p)
	  for (int k = 0; k < (tty_p ? 1 : g->slice.guides.count); k++)
	    guides = Fcons (make_fixnum (tty_p ? x
					 : (x + g->slice.guides.x
					    + k * g->slice.guides.step)),
			    guides);
      result = Fcons (Fcons (make_fixnum (vpos),
			     Fcons (make_fixnum (row->indent_guides >> 8
						 & 0xff),
				    Fcons (make_fixnum (row->indent_guides >> 16
							& 0xff),
					   Fnreverse (guides)))),
		      result);
    }
  return result;
}

void
syms_of_indent_guides (void)
{
  DEFSYM (Qindent_guide, "indent-guide");
  DEFSYM (Qindent_guide_current, "indent-guide-current");
  DEFSYM (Qindent_guide_outside, "indent-guide-outside");
  DEFSYM (Qblock, "block");
  DEFSYM (Qhighlight, "highlight");

  DEFVAR_LISP ("indent-guides", Vindent_guides,
    doc: /* Number of columns between two indent guides, or nil for none.
Indent guides are vertical lines in the indentation, at every multiple of
this number of columns.  Usually `indent-guides-mode' sets this variable.  */);
  Vindent_guides = Qnil;
  DEFSYM (Qindent_guides, "indent-guides");
  Fmake_variable_buffer_local (Qindent_guides);

  DEFVAR_LISP ("indent-guides-highlight", Vindent_guides_highlight,
    doc: /* Which lines show the indent guide of point's depth in another face.
The value `depth' means all lines, `block' only those of the block of code
that point is in, and nil none.  The face is `indent-guide-current'.  */);
  Vindent_guides_highlight = intern_c_string ("depth");

  DEFVAR_BOOL ("indent-guides-dashed", indent_guides_dashed,
    doc: /* Non-nil means that indent guides are dashed lines.
The one in the face `indent-guide-current' is always solid.  This has no
effect on text terminals.  */);
  indent_guides_dashed = true;

  DEFVAR_LISP ("indent-guides-depth-faces", Vindent_guides_depth_faces,
    doc: /* Faces that give indent guides a color for each level, or nil.
The first face is for the first guide of a line, and so on, and the list is
repeated.  Only the first eight faces are used.  A face that is not defined
counts as the default face; `outline-1' and similar ones are defined when
the library `outline' is loaded.

The color of a guide is between the foreground of the face and the background
of the text.  The guide of point's depth has all of the foreground color, and
guides outside of the scope are dim, unless `indent-guide-current' or
`indent-guide-outside' has a background.  The face `indent-guide' has no
effect.  On text terminals, those two faces are used as they are, and
other guides have the foreground color.  */);
  Vindent_guides_depth_faces = Qnil;

  DEFVAR_LISP ("indent-guides-flat-brackets", Vindent_guides_flat_brackets,
    doc: /* List of open brackets whose text gets guides for one level only.
Elements are the characters `(', `[' and `{'.  Brackets and blocks inside of
such a bracket have no guides of their own.  If a line leaves several
brackets open, only the last one counts.  Brackets in a comment after code
and in strings of several lines count too.

For example, (?\\( ?\\[ ?{) is useful in Python, but not in languages that
have whole blocks of code in such brackets, like Lisp.  */);
  Vindent_guides_flat_brackets = Qnil;

  DEFVAR_BOOL ("indent-guides-scope-only", indent_guides_scope_only,
    doc: /* Non-nil means to show no indent guides outside of the scope of point.
These are the guides that have the face `indent-guide-outside' otherwise.
If point is not in a scope, there are no guides.  This has no effect in
buffers where `indent-guides-scope-function' is nil.  */);
  indent_guides_scope_only = false;

  DEFVAR_LISP ("indent-guides-character", Vindent_guides_character,
    doc: /* Character that shows indent guides on text terminals.
If it is not a character of width 1, a `|' is used.  */);
  Vindent_guides_character = Qnil;

  DEFVAR_LISP ("indent-guides-scope-function", Vindent_guides_scope_function,
    doc: /* Function that returns the scope of a position, or nil.
Redisplay calls it with the position where the text of point's line begins.
The value is a cons cell (BEG . END) of buffer positions, or nil.  Guides
on lines outside of it and guides around it have the face
`indent-guide-outside'.  */);
  Vindent_guides_scope_function = Qnil;
  DEFSYM (Qindent_guides_scope_function, "indent-guides-scope-function");
  Fmake_variable_buffer_local (Qindent_guides_scope_function);

  defsubr (&Sindent_guides__displayed);
}
