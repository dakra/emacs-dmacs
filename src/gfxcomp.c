/* gfxcomp.c --- Effects of the GPU display backend.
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

#include <config.h>

#if defined HAVE_MTL || defined HAVE_GFX_GL

#include <math.h>

#include "lisp.h"
#include "dispextern.h"
#include "frame.h"
#include "window.h"
#include "buffer.h"

#include "gfxcanvas.h"
#include "gfxcomp.h"
#include "gfxdrv.h"

struct gfx_settings gfx_settings =
  {
    .cursor_mode = GFX_CURSOR_BLOCK,
    .trail_length = 20,
    .smear_duration = 0.12f,
    .shader_margin = -1,
    .animations = true,
    .window_dim_color = -1,
  };

pthread_mutex_t gfx_comp_mutex = PTHREAD_MUTEX_INITIALIZER;

void
gfx_comp_lock (void)
{
  pthread_mutex_lock (&gfx_comp_mutex);
}

void
gfx_comp_unlock (void)
{
  pthread_mutex_unlock (&gfx_comp_mutex);
}

struct gfx_comp *
gfx_frame_comp (struct frame *f)
{
  return gfx_drv && gfx_drv->comp ? gfx_drv->comp (f) : NULL;
}


/* The cursor effects.  */

/* The angular frequency of the spring, which is critically damped: it
   settles in about 150 ms.  */
static const float SPRING_OMEGA = 8;

/* How many seconds a sample of the trail is visible.  */
static const float TRAIL_LIFETIME = 0.40f;

/* How many seconds a particle or ring is visible.  */
static const float PARTICLE_LIFETIME = 0.6f;

/* How many seconds the cursor of GFX_CURSOR_SMOOTH takes to its cell.  */
static const double SLIDE_DURATION = 0.08;

/* The corners of a cell, clockwise from the top left one.  */
static const float corner_x[4] = { 0, 1, 1, 0 };
static const float corner_y[4] = { 0, 0, 1, 1 };

static void
gfx_step_spring (struct gfx_spring *s, float target, float dt)
{
  float c1 = s->pos - target;
  float c2 = s->vel + SPRING_OMEGA * c1;
  float e = expf (-SPRING_OMEGA * dt);
  s->pos = target + (c1 + c2 * dt) * e;
  s->vel = (c2 - SPRING_OMEGA * (c1 + c2 * dt)) * e;
}

/* Let the four corners move to the cell at X, Y.  Those on the leading
   side of the motion jump there at once and the trailing ones follow, so
   that the cursor stretches from where it was and then contracts into
   the new cell.  That takes the smear duration for a move of 100 pixels
   or more; below, it shrinks with the logarithm of the distance, to half
   of it for 10 pixels or less.  */
static void
gfx_start_smear (struct gfx_animator *a, float x, float y,
		 float width, float height)
{
  float old_x = 0, old_y = 0;
  for (int i = 0; i < 4; i++)
    {
      old_x += a->smear_x[i] / 4;
      old_y += a->smear_y[i] / 4;
    }
  float dx = x + width / 2 - old_x, dy = y + height / 2 - old_y;
  float distance = sqrtf (dx * dx + dy * dy);
  /* At rest, the corners are those of the cell last shown, unless the
     cursor has not been in this mode since.  */
  bool snap = ((!a->smearing
		&& (a->width == 0
		    || a->smear_x[0] != a->x || a->smear_y[0] != a->y))
	       || a->suppress
	       || gfx_settings.smear_duration <= 0
	       || distance < 0.5f);
  float duration = (gfx_settings.smear_duration
		    * log10f (min (max (distance, 10.0f), 100.0f)) / 2);
  float tau = duration / 3;	/* 95% of the way after DURATION */
  for (int i = 0; i < 4; i++)
    {
      /* The cosine of the angle between the direction of the corner, from
	 the center of the cell, and that of the motion.  */
      float cosine = 0;
      if (!snap)
	{
	  float cx = corner_x[i] - 0.5f, cy = corner_y[i] - 0.5f;
	  cosine = ((cx * dx + cy * dy)
		    / (distance * sqrtf (cx * cx + cy * cy)));
	}
      if (snap || cosine > 0.1f)
	{
	  a->smear_x[i] = x + corner_x[i] * width;
	  a->smear_y[i] = y + corner_y[i] * height;
	  a->smear_tau[i] = 0;
	}
      else
	a->smear_tau[i] = tau * (0.5f + 0.5f * -cosine);
    }
  a->smearing = !snap;
}

/* Set *X, *Y, *WIDTH and *HEIGHT to the place of the cursor at the time
   NOW.  It slides fast at first.  */
static void
gfx_slide_place (const struct gfx_animator *a, double now, float *x, float *y,
		 float *width, float *height)
{
  float left = 1 - min ((now - a->slide_start) / SLIDE_DURATION, 1);
  left *= left * left;
  *x = a->x + (a->slide_x - a->x) * left;
  *y = a->y + (a->slide_y - a->y) * left;
  *width = a->width + (a->slide_width - a->width) * left;
  *height = a->height + (a->slide_height - a->height) * left;
}

/* Start the rings or particles of the current mode around the cell of C.
   They start near its edge, because the cursor hides what is inside.  */
static void
gfx_start_particles (struct gfx_animator *a, const struct gfx_cursor *c)
{
  bool dust = gfx_settings.cursor_mode == GFX_CURSOR_PIXIEDUST;
  int count = (dust ? 12
	       : gfx_settings.cursor_mode == GFX_CURSOR_RIPPLE ? 3 : 1);
  for (int i = 0; i < count && a->particle_count < GFX_PARTICLES_MAX; i++)
    {
      float angle = i * 2.399f;	/* the golden angle */
      float dx = dust ? cosf (angle) : 0, dy = dust ? sinf (angle) : 0;
      a->particles[a->particle_count++] = (struct gfx_particle)
	{
	  .x = c->x + c->width * (1 + dx) / 2,
	  .y = c->y + c->height * (1 + dy) / 2,
	  .vx = dx * 40, .vy = dy * 40,
	  .size = dust ? 3 : 2,
	  .radius = dust ? 0 : min (c->width, c->height) / 2.0f,
	  .growth = dust ? 0 : 120.0f * (count - i) / count,
	  .color = a->color ? a->color : 0x88C0D0,
	};
    }
}

/* The shader gets the time as a float, which is too coarse for an
   animation after some hours.  Its clock starts again when it has been
   running for this many seconds.  */
static const double SHADER_CLOCK_MAX = 1000;

/* Note a move to the cell of C, and let the shader run from the time NOW
   on if there is one.  */
static void
gfx_start_shader (struct gfx_animator *a, const struct gfx_cursor *c,
		  double now)
{
  struct gfx_shader_cursor new = { c->x, c->y, c->width, c->height,
				   c->color, c->style };
  /* The first placement is not a motion.  */
  bool run = (gfx_settings.cursor_mode == GFX_CURSOR_SHADER
	      && gfx_settings.shader_duration > 0
	      && !a->suppress && a->shader_new.width > 0);
  a->shader_old = run ? a->shader_new : new;
  a->shader_new = new;
  a->shader_start = now;
  if (run && !a->shading)
    {
      a->shader_last = now;
      if (now - a->shader_epoch > SHADER_CLOCK_MAX)
	{
	  a->shader_epoch = now;
	  a->shader_frame = 0;
	}
    }
  a->shading = run;
}

/* Move the cursor of A to the cell of C at the time NOW and start the
   effects that go with it.  */
static void
gfx_place_cursor (struct gfx_animator *a, const struct gfx_cursor *c,
		  double now)
{
  enum gfx_cursor_mode mode = gfx_settings.cursor_mode;
  float x = c->x, y = c->y;

  /* The first placement is not a motion.  */
  if (a->width == 0)
    {
      a->x = x;
      a->y = y;
    }
  if (a->width == 0 || mode != GFX_CURSOR_SPRING)
    {
      a->spring_x = (struct gfx_spring) { x, 0 };
      a->spring_y = (struct gfx_spring) { y, 0 };
    }

  float dx = x - a->x, dy = y - a->y;
  if (!a->suppress
      && (fabsf (dx) > c->cell_width * 1.5f
	  || fabsf (dy) > c->cell_height * 1.5f)
      && (mode == GFX_CURSOR_PIXIEDUST || mode == GFX_CURSOR_SONICBOOM
	  || mode == GFX_CURSOR_RIPPLE))
    gfx_start_particles (a, c);

  if (mode == GFX_CURSOR_SMEAR)
    gfx_start_smear (a, x, y, c->width, c->height);

  gfx_start_shader (a, c, now);

  if (!a->suppress && mode == GFX_CURSOR_TORPEDO
      && (fabsf (dx) > 1 || fabsf (dy) > 1))
    {
      int slot = (a->trail_head + a->trail_count) % GFX_TRAIL_MAX;
      a->trail_x[slot] = a->x;
      a->trail_y[slot] = a->y;
      a->trail_age[slot] = 0;
      if (a->trail_count < gfx_settings.trail_length)
	a->trail_count++;
      else
	a->trail_head = (a->trail_head + 1) % GFX_TRAIL_MAX;
    }

  a->x = x;
  a->y = y;
  a->width = c->width;
  a->height = c->height;
}

/* Advance the effects of A by DT seconds to the time NOW.  Return whether
   any is still running.  */
static bool
gfx_step_animator (struct gfx_animator *a, float dt, double now)
{
  enum gfx_cursor_mode mode = gfx_settings.cursor_mode;
  bool active = false;

  if (mode == GFX_CURSOR_SPRING)
    {
      gfx_step_spring (&a->spring_x, a->x, dt);
      gfx_step_spring (&a->spring_y, a->y, dt);
      active = (fabsf (a->spring_x.pos - a->x) > 0.5f
		|| fabsf (a->spring_y.pos - a->y) > 0.5f);
      if (!active)
	{
	  a->spring_x = (struct gfx_spring) { a->x, 0 };
	  a->spring_y = (struct gfx_spring) { a->y, 0 };
	}
    }

  if (mode == GFX_CURSOR_SMEAR && a->smearing)
    {
      a->smearing = false;
      for (int i = 0; i < 4; i++)
	{
	  float x = a->x + corner_x[i] * a->width;
	  float y = a->y + corner_y[i] * a->height;
	  if (a->smear_tau[i] > 0)
	    {
	      float k = 1 - expf (-dt / a->smear_tau[i]);
	      a->smear_x[i] += (x - a->smear_x[i]) * k;
	      a->smear_y[i] += (y - a->smear_y[i]) * k;
	    }
	  if (fabsf (x - a->smear_x[i]) < 0.5f
	      && fabsf (y - a->smear_y[i]) < 0.5f)
	    {
	      a->smear_x[i] = x;
	      a->smear_y[i] = y;
	    }
	  else
	    a->smearing = true;
	}
      active |= a->smearing;
    }

  if (mode == GFX_CURSOR_TORPEDO && a->trail_count > 0)
    {
      for (int i = 0; i < a->trail_count; i++)
	a->trail_age[(a->trail_head + i) % GFX_TRAIL_MAX] += dt;
      while (a->trail_count > 0
	     && a->trail_age[a->trail_head] >= TRAIL_LIFETIME)
	{
	  a->trail_head = (a->trail_head + 1) % GFX_TRAIL_MAX;
	  a->trail_count--;
	}
      active |= a->trail_count > 0;
    }

  if (a->particle_count > 0)
    {
      /* The drag is 0.92 per step at 30 steps a second.  */
      float drag = powf (0.92f, dt * 30);
      int alive = 0;
      for (int i = 0; i < a->particle_count; i++)
	{
	  struct gfx_particle *p = &a->particles[i];
	  p->age += dt / PARTICLE_LIFETIME;
	  if (p->age >= 1)
	    continue;
	  p->x += p->vx * dt;
	  p->y += p->vy * dt;
	  p->radius += p->growth * dt;
	  p->vx *= drag;
	  p->vy *= drag;
	  p->growth *= drag;
	  a->particles[alive++] = *p;
	}
      a->particle_count = alive;
      active |= alive > 0;
    }

  a->shading = (a->shading && mode == GFX_CURSOR_SHADER
		&& now < a->shader_start + gfx_settings.shader_duration);
  active |= a->shading;

  if (a->slide_start > 0)
    {
      float x, y, width, height;
      gfx_slide_place (a, now, &x, &y, &width, &height);
      /* The rest of the way would not be visible, but delay new text.  */
      if (fabsf (x - a->x) < 0.5f && fabsf (y - a->y) < 0.5f
	  && fabsf (width - a->width) < 0.5f
	  && fabsf (height - a->height) < 0.5f)
	a->slide_start = 0;
      active |= a->slide_start > 0;
    }

  return active;
}

/* Return whether an overlay draws the cursor.  In the other modes
   redisplay does, with the character in it, and there is no more than an
   effect on top.  */
static bool
gfx_overlay_cursor_p (void)
{
  switch (gfx_settings.cursor_mode)
    {
    case GFX_CURSOR_SPRING:
    case GFX_CURSOR_TORPEDO:
    case GFX_CURSOR_HOLLOW:
    case GFX_CURSOR_BEAM:
      return true;
    default:
      return false;
    }
}

/* Note what W shows, and return whether point has moved or text was edited
   in it since the last time, but the text was not scrolled.  */
static bool
gfx_point_moved_p (struct gfx_comp *c, struct window *w)
{
  /* A mouse highlight, for example, draws the cursor again between a
     command and the redisplay after it.  */
  if (!redisplaying_p)
    return false;
  struct buffer *b = XBUFFER (w->contents);
  struct gfx_cursor_view old = c->view, new = {
    .window = w->sequence_number,
    .left = WINDOW_LEFT_EDGE_X (w),
    .top = WINDOW_TOP_EDGE_Y (w),
    .buffer = b,
    .start = marker_position (w->start),
    .hscroll = w->hscroll,
    .vscroll = w->vscroll,
    .point = (w == XWINDOW (selected_window)
	      ? BUF_PT (b) : marker_position (w->pointm)),
    .chars_modiff = BUF_CHARS_MODIFF (b),
  };
  c->view = new;
  return (new.window == old.window && new.left == old.left
	  && new.top == old.top && new.buffer == old.buffer
	  && new.start == old.start && new.hscroll == old.hscroll
	  && new.vscroll == old.vscroll
	  && (new.point != old.point
	      || new.chars_modiff != old.chars_modiff));
}

/* Return whether NEW is on the line of OLD or on one next to it.  */
static bool
gfx_near_p (const struct gfx_cursor *old, const struct gfx_cursor *new)
{
  int low = min (old->cell_height, new->cell_height);
  int high = max (old->cell_height, new->cell_height);
  /* An image can be much higher than the text.  */
  return high <= 2 * low && 2 * eabs (new->y - old->y) <= 3 * high;
}

bool
gfx_note_cursor (struct frame *f, int x, int y, int width, int height,
		 int cell_width, int cell_height, unsigned long color)
{
  struct gfx_comp *comp = gfx_frame_comp (f);
  if (!comp || !gfx_settings.animations)
    return false;

  /* Most overlays would fill a hollow cursor, such as the one of a frame
     without the focus.  Leave it to redisplay.  */
  struct window *w = XWINDOW (f->selected_window);
  bool overlay = gfx_overlay_cursor_p ();
  bool hollow = overlay && w->phys_cursor_type == HOLLOW_BOX_CURSOR;
  int style = (w->phys_cursor_type == HOLLOW_BOX_CURSOR ? 1
	       : w->phys_cursor_type == BAR_CURSOR ? 2
	       : w->phys_cursor_type == HBAR_CURSOR ? 3 : 0);

  struct gfx_cursor *old = &comp->next.cursor;
  bool empty = width <= 0 || height <= 0;
  if (!empty || !w->cursor_off_p)
    old->absent = empty;

  struct gfx_cursor new = *old;
  if (empty)
    new.hidden = true;
  else
    {
      /* Blinked off, the cursor can still have a rect: the one of the
	 window's blink-off cursor type.  */
      new.hidden = w->cursor_off_p || hollow;
      /* The top byte marks the color as set, so that black (0) is not
	 taken for no color.  */
      new.color = color | 0xFF000000;
      bool moved = gfx_point_moved_p (comp, w);
      if (x != new.x || y != new.y
	  || width != new.width || height != new.height)
	{
	  new.x = x;
	  new.y = y;
	  new.width = width;
	  new.height = height;
	  new.cell_width = cell_width;
	  new.cell_height = cell_height;
	  new.style = style;
	  new.suppress = gfx_settings.suppress_effects;
	  new.serial++;
	  if (!(gfx_settings.cursor_mode == GFX_CURSOR_SMOOTH
		&& moved && !new.suppress && style != 1
		&& gfx_near_p (old, &new)
		&& gfx_drv->keep_cell (f, x, y, width, height)))
	    new.jump = new.serial;
	  gfx_end_cursor_fade (f);
	}
    }
  if (new.serial != old->serial || new.hidden != old->hidden
      || new.color != old->color)
    {
      *old = new;
      /* Outside a render cycle, as when a focus change redraws the
	 cursor, nothing else publishes the change.  */
      gfx_drv->present (f);
    }
  return overlay && !hollow;
}


/* The marks of the selected window.  */

/* The window of F to mark as the selected one, or NULL if F should not
   mark any: only the frame with the input focus does (or the root of
   the focused child frame).  While the minibuffer is selected, that is
   the window it was entered from.  */
static struct window *
gfx_marked_window (struct frame *f)
{
  struct frame *focus = gfx_drv->focus_frame (f);
  if (!focus || root_frame (focus) != f)
    return NULL;

  Lisp_Object window = f->selected_window;
  if (MINI_WINDOW_P (XWINDOW (window)))
    window = minibuf_selected_window;
  if (!WINDOW_LIVE_P (window) || WINDOW_XFRAME (XWINDOW (window)) != f)
    return NULL;
  return XWINDOW (window);
}

/* The rect of window W of F, without W's dividers.  Where W touches the
   frame's internal border, the rect extends up to OUTSET pixels into
   it, and as far into a gap between the windows.  */
static struct gfx_rect
gfx_window_rect (struct frame *f, struct window *w, int outset)
{
  int border = FRAME_INTERNAL_BORDER_WIDTH (f);
  int x0 = WINDOW_LEFT_EDGE_X (w), y0 = WINDOW_TOP_EDGE_Y (w);
  int x1 = WINDOW_RIGHT_EDGE_X (w), y1 = WINDOW_BOTTOM_EDGE_Y (w);

  /* How far it extends into a divider.  Two windows share the gap.  */
  int inset = 0;
  if (gfx_settings.window_gap && !FRAME_PARENT_FRAME (f))
    inset = min (outset, min (FRAME_RIGHT_DIVIDER_WIDTH (f),
			      FRAME_BOTTOM_DIVIDER_WIDTH (f)) / 2);
  outset = min (border, outset);
  bool right = x1 == FRAME_PIXEL_WIDTH (f) - border;
  bool bottom = y1 == FRAME_PIXEL_HEIGHT (f) - border;
  x1 += right ? outset : inset - WINDOW_RIGHT_DIVIDER_WIDTH (w);
  y1 += bottom ? outset : inset - WINDOW_BOTTOM_DIVIDER_WIDTH (w);
  x0 -= x0 == border ? outset : inset;
  y0 -= y0 == border + FRAME_TOP_MARGIN_HEIGHT (f) ? outset : inset;
  return (struct gfx_rect) { x0, y0, x1 - x0, y1 - y0 };
}

static bool
gfx_rect_equal_p (struct gfx_rect a, struct gfx_rect b)
{
  return (a.x == b.x && a.y == b.y
	  && a.width == b.width && a.height == b.height);
}

static bool
gfx_rect_empty_p (struct gfx_rect r)
{
  return r.width <= 0 || r.height <= 0;
}

/* Add the rects of W, its next siblings and the windows in them, with
   their borders, to the COUNT rects in RECTS, and return the new count.
   Set *INDEX to the place of MARKED.  */
static int
gfx_add_windows (struct frame *f, struct window *w, struct window *marked,
		 int *index, struct gfx_rect *rects, int count)
{
  const struct gfx_scene *s = &gfx_frame_comp (f)->next;
  for (; w; w = NILP (w->next) ? NULL : XWINDOW (w->next))
    if (WINDOWP (w->contents))
      count = gfx_add_windows (f, XWINDOW (w->contents), marked, index,
			       rects, count);
    else if (!MINI_WINDOW_P (w) && count < GFX_WINDOWS_MAX)
      {
	if (w == marked)
	  *index = count;
	bool border_p = w == marked || s->outline;
	rects[count++] = gfx_window_rect (f, w, border_p ? s->border_width : 0);
      }
  return count;
}

/* The window that gfx_marked_window returned last for any frame, NULL
   results aside.  To compare with only: it may have been deleted.  */
static struct window *gfx_marked_last;

void
gfx_update_window_marks (struct frame *f, bool force)
{
  struct gfx_comp *comp = gfx_frame_comp (f);
  if (!comp)
    return;

  struct gfx_scene *s = &comp->next;
  bool dim = gfx_settings.window_dim > 0;
  struct window *w = gfx_marked_window (f);
  struct gfx_rect border = { 0 }, dimmed = { 0 }, lit = { 0 };
  struct gfx_rect windows[GFX_WINDOWS_MAX];
  int count = 0, marked = -1;
  /* How far a window reaches into the internal border for the overlays.  */
  int outset = INT_MAX;
  if (!FRAME_PARENT_FRAME (f)
      && (gfx_settings.window_radius > 0 || gfx_settings.window_gap
	  || (s->border_width > 0 && s->outline)))
    {
      outset = s->border_width;
      count = gfx_add_windows (f, XWINDOW (FRAME_ROOT_WINDOW (f)), w, &marked,
			       windows, 0);
      s->window_radius = gfx_settings.window_radius;
      s->gap_color = gfx_internal_border_color (f);
    }
  /* The border uses the frame's internal border where the window touches
     it, so that less of the window is covered.  */
  if (w && s->border_width > 0)
    border = gfx_window_rect (f, w, s->border_width);
  if (w && dim)
    {
      dimmed = gfx_window_rect (f, XWINDOW (FRAME_ROOT_WINDOW (f)), outset);
      lit = gfx_window_rect (f, w, outset);
    }

  /* A window flashes when it is marked instead of another one, and the
     flash follows a change of the window's position or size.  */
  bool flash = false;
  double now = gfx_drv->now ();
  if (w && w != gfx_marked_last)
    {
      if (gfx_settings.window_flash > 0
	  && gfx_settings.window_flash_opacity > 0 && gfx_marked_last)
	{
	  s->flash = gfx_window_rect (f, w, outset);
	  s->flash_start = now;
	  s->flash_duration = gfx_settings.window_flash;
	  s->flash_opacity = gfx_settings.window_flash_opacity;
	  flash = true;
	}
      else if (now < s->flash_start + s->flash_duration)
	{
	  /* End the flash of the window that was marked before.  */
	  s->flash_duration = 0;
	  flash = true;
	}
      gfx_marked_last = w;
    }
  else if (w && now < s->flash_start + s->flash_duration)
    {
      struct gfx_rect r = gfx_window_rect (f, w, outset);
      flash = !gfx_rect_equal_p (r, s->flash);
      s->flash = r;
    }

  if (gfx_rect_equal_p (border, s->border)
      && gfx_rect_equal_p (dimmed, s->dimmed)
      && gfx_rect_equal_p (lit, s->lit)
      && count == s->window_count && marked == s->window_marked
      && memcmp (windows, s->windows, count * sizeof *windows) == 0
      && !(force && ((w && (s->border_width > 0 || dim)) || count > 0))
      && !flash)
    return;
  s->border = border;
  s->dimmed = dimmed;
  s->lit = lit;
  memcpy (s->windows, windows, count * sizeof *windows);
  s->window_count = count;
  s->window_marked = marked;
  if (FRAME_VISIBLE_P (f))
    gfx_drv->present (f);
}


/* The cross-fade.  */

bool
gfx_start_fade (struct frame *f, float secs)
{
  struct gfx_comp *c = gfx_frame_comp (f);
  if (!c || ! (secs > 0) || gfx_blank_p (f)
      || !gfx_drv->take_snapshot (f))
    return false;
  c->next.fade_start = gfx_drv->now ();
  c->next.fade_duration = secs;
  c->next.fade_cursor = c->next.fade_in = false;
  return true;
}

bool
gfx_start_cursor_fade (struct frame *f, float secs)
{
  struct gfx_comp *c = gfx_frame_comp (f);
  if (!c || !gfx_settings.animations || c->next.cursor.absent
      || (!c->next.fade_cursor && gfx_fade_active_p (f))
      || !gfx_start_fade (f, secs))
    return false;
  c->next.fade_cursor = true;
  c->next.fade_shown = !c->next.cursor.hidden;
  return true;
}

void
gfx_end_cursor_fade (struct frame *f)
{
  struct gfx_comp *c = gfx_frame_comp (f);
  if (c && c->next.fade_cursor)
    c->next.fade_duration = 0;
}

void
gfx_note_text_change (struct frame *f, int x, int y, int width, int height)
{
  struct gfx_comp *c = gfx_frame_comp (f);
  if (!c)
    return;
  struct gfx_cursor *cursor = &c->next.cursor;
  if (x < cursor->x + cursor->width && cursor->x < x + width
      && y < cursor->y + cursor->height && cursor->y < y + height)
    {
      gfx_end_cursor_fade (f);
      cursor->jump = cursor->serial;
    }
}

/* Return the opacity of the snapshot of S at the time NOW, or 0 if there is
   none.  */
static float
gfx_fade_opacity (const struct gfx_scene *s, double now)
{
  float t = (s->fade_duration > 0
	     ? (now - s->fade_start) / s->fade_duration : 1);
  if (t >= 1)
    return 0;
  float a = 1 - max (t, 0);
  return a * a * (3 - 2 * a);
}

/* Return whether the cross-fade of F is running or its last present has
   not been replaced by one without it.  */
bool
gfx_fade_active_p (struct frame *f)
{
  struct gfx_comp *c = gfx_frame_comp (f);
  if (!c)
    return false;
  gfx_comp_lock ();
  bool active = c->fading;
  gfx_comp_unlock ();
  return (active
	  || gfx_drv->now () < c->next.fade_start + c->next.fade_duration);
}


/* Publishing and presenting.  */

/* Drawing that is held back stops holding back presents after this many
   seconds.  */
static const double HOLD_TIMEOUT = 0.25;

/* Only child frames have round corners, and no child frame whose window has
   more than what Emacs draws: a title bar, a menu bar or a tool bar.  */
float
gfx_corner_radius (struct frame *f)
{
  if (!FRAME_PARENT_FRAME (f) || !FRAME_UNDECORATED (f))
    return 0;
#ifndef HAVE_NS
  /* On NS, these are set for undecorated frames, too, whose window has
     neither of the bars.  */
  if (FRAME_EXTERNAL_MENU_BAR (f) || FRAME_EXTERNAL_TOOL_BAR (f))
    return 0;
#endif
  Lisp_Object parameter = get_frame_param (f, Qcorner_radius);
  double radius = (NUMBERP (parameter) ? XFLOATINT (parameter)
		   : gfx_settings.child_radius);
  double most = min (FRAME_PIXEL_WIDTH (f), FRAME_PIXEL_HEIGHT (f)) / 2.0;
  return radius > 0 ? min (radius, most) : 0;
}

void
gfx_comp_publish (struct gfx_comp *c, struct frame *f)
{
  struct gfx_scene *s = &c->next;
  if (s->fade_duration > 0
      && gfx_drv->now () >= s->fade_start + s->fade_duration)
    s->fade_duration = 0;
  s->background = gfx_drv->frame_background (f);
  s->image = gfx_image_p (f);
  s->corner_radius = gfx_corner_radius (f);
  s->corner_width = FRAME_INTERNAL_BORDER_WIDTH (f);
  s->dim = gfx_settings.window_dim;
  s->dim_color = (gfx_settings.window_dim_color >= 0
		  ? gfx_settings.window_dim_color : s->background);
  if (s->flash_duration > 0)
    s->flash_color = gfx_drv->frame_foreground (f);
  if (gfx_settings.cursor_mode == GFX_CURSOR_SHADER)
    {
      bool focused = gfx_drv->focus_frame (f) == f;
      if (focused && !s->focused)
	s->focus_time = gfx_drv->now ();
      s->focused = focused;
      s->foreground = gfx_drv->frame_foreground (f);
    }

  double draw = c->scene.latency_draw, input = c->scene.latency_input;
  c->scene = *s;
  if (draw != 0)
    c->scene.latency_draw = draw;
  if (input != 0)
    c->scene.latency_input = input;
  s->latency_draw = s->latency_input = 0;

  gfx_place_canvases (c, f);

  c->held = 0;
  c->dirty = true;
  c->wake = 0;
}

void
gfx_comp_hold (struct gfx_comp *c)
{
  if (c->held == 0)
    c->held = gfx_drv->now ();
}

bool
gfx_comp_changed_p (struct gfx_comp *c)
{
  return (c->dirty || c->effects || c->fading || c->flashing
	  || c->video_changed || gfx_canvas_changed_p (c));
}

double
gfx_comp_due (struct gfx_comp *c)
{
  return c->held > 0 ? max (c->wake, c->held + HOLD_TIMEOUT) : c->wake;
}

unsigned
gfx_comp_step (struct gfx_comp *c, double now)
{
  unsigned why = ((c->requested ? GFX_DUE_REQUEST : 0)
		  | (c->effects ? GFX_DUE_EFFECT : 0)
		  | (c->fading || c->flashing ? GFX_DUE_FADE : 0)
		  | (c->video_changed ? GFX_DUE_VIDEO : 0)
		  | (gfx_canvas_changed_p (c) ? GFX_DUE_CANVAS : 0));
  c->requested = false;

  if (gfx_settings.animations)
    {
      const struct gfx_cursor *cursor = &c->scene.cursor;
      struct gfx_animator *a = &c->animator;
      a->hidden = cursor->hidden;
      a->color = cursor->color;
      if (c->cursor_serial != cursor->serial)
	{
	  /* Has the cursor jumped since the last present?  */
	  bool slide = (!a->absent
			&& (int) (cursor->jump - c->cursor_serial) <= 0);
	  c->cursor_serial = cursor->serial;
	  a->suppress = cursor->suppress;
	  gfx_slide_place (a, now, &a->slide_x, &a->slide_y,
			   &a->slide_width, &a->slide_height);
	  /* The first present shows it on its way.  */
	  double interval = c->scene.interval > 0 ? c->scene.interval : 1.0 / 60;
	  a->slide_start = slide ? now - interval : 0;
	  gfx_place_cursor (a, cursor, now);
	}
      else if (cursor->jump == cursor->serial)
	a->slide_start = 0;
      a->absent = cursor->absent;
      /* Effects that start with this present show their first step.  */
      c->effects = gfx_step_animator (a, (c->effects
					  ? min (now - c->stepped, 0.1) : 0),
				      now);
    }
  else
    c->effects = false;
  c->stepped = now;
  float old = c->scene.fade_cursor ? gfx_fade_opacity (&c->scene, now) : 0;
  c->animator.opacity = ((c->scene.fade_shown ? old : 0)
			 + (c->animator.hidden ? 0 : 1 - old));
  return why;
}

struct gfx_rect
gfx_cover (int image_width, int image_height, int width, int height)
{
  double scale = max ((double) width / image_width,
		      (double) height / image_height);
  int w = ceil (image_width * scale), h = ceil (image_height * scale);
  return (struct gfx_rect) { (width - w) / 2, (height - h) / 2, w, h };
}

static void
gfx_shader_color (float *rgb, unsigned long color)
{
  for (int i = 0; i < 3; i++)
    rgb[i] = (color >> (16 - 8 * i) & 0xFF) / 255.0f;
}

/* Tell the shader about the cursor S in pixels of 1 / SCALE device
   pixels.  */
static void
gfx_shader_cursor (float *rect, float *color,
		   const struct gfx_shader_cursor *s, float scale)
{
  rect[0] = s->x * scale;
  rect[1] = (s->y + s->height) * scale;
  rect[2] = s->width * scale;
  rect[3] = s->height * scale;
  gfx_shader_color (color, s->color);
  color[3] = 1;
}

bool
gfx_comp_shader (struct gfx_comp *c, double now, int width, int height,
		 struct gfx_shader_uniforms *u, struct gfx_rect *area)
{
  struct gfx_animator *a = &c->animator;
  const struct gfx_scene *s = &c->scene;
  if (!c->effects || !a->shading || s->width <= 0)
    return false;

  float scale = width / s->width;
  *u = (struct gfx_shader_uniforms)
    {
      .resolution = { width, height, 1 },
      .time = now - a->shader_epoch,
      .time_delta = now - a->shader_last,
      .frame_rate = s->interval > 0 ? 1 / s->interval : 60,
      .frame = a->shader_frame++,
      .channel_resolution = { { width, height, 1 } },
      .cursor_style = a->shader_new.style,
      .old_cursor_style = a->shader_old.style,
      .cursor_visible = !a->hidden,
      .cursor_time = a->shader_start - a->shader_epoch,
      .focus_time = max (s->focus_time - a->shader_epoch, 0),
      .focus = s->focused,
    };
  a->shader_last = now;
  gfx_shader_cursor (u->cursor, u->cursor_color, &a->shader_new, scale);
  gfx_shader_cursor (u->old_cursor, u->old_cursor_color, &a->shader_old,
		     scale);
  gfx_shader_color (u->background, s->background);
  gfx_shader_color (u->foreground, s->foreground);
  gfx_shader_color (u->text_cursor_color, a->color);
  gfx_shader_color (u->cursor_text, s->background);

  *area = (struct gfx_rect) { 0, 0, width, height };
  if (gfx_settings.shader_margin >= 0)
    {
      const struct gfx_shader_cursor *p = &a->shader_old, *q = &a->shader_new;
      float margin = gfx_settings.shader_margin;
      float x0 = min (p->x, q->x) - margin, y0 = min (p->y, q->y) - margin;
      float x1 = max (p->x + p->width, q->x + q->width) + margin;
      float y1 = max (p->y + p->height, q->y + q->height) + margin;
      area->x = clip_to_bounds (0, x0 * scale, width);
      area->y = clip_to_bounds (0, y0 * scale, height);
      area->width = clip_to_bounds (0, x1 * scale, width) - area->x;
      area->height = clip_to_bounds (0, y1 * scale, height) - area->y;
    }
  return area->width > 0 && area->height > 0;
}

void
gfx_comp_presented (struct gfx_comp *c, double now)
{
  c->scene.latency_input = c->scene.latency_draw = 0;
  c->dirty = c->video_changed = false;
  /* The pictures of a canvas come at a steady pace.  Go on from the time
     that this present was due: delays would add up to a lost picture.  */
  double interval = c->scene.interval;
  double due = c->wake;
  c->wake = interval + (now < gfx_canvas_active (c) && due > now - interval / 2
			? due : now);
}


/* The overlays.  */

struct gfx_painter
{
  void (*draw) (void *data, const struct gfx_quad *quad);
  void *data;
};

/* Return a quad of KIND, at the origin and without a size, in COLOR with
   the opacity A.  */
static struct gfx_quad
gfx_colored_quad (enum gfx_quad_kind kind, unsigned long color, float a)
{
  return (struct gfx_quad) { .kind = kind,
			     .r = (color >> 16 & 0xFF) / 255.0f,
			     .g = (color >> 8 & 0xFF) / 255.0f,
			     .b = (color & 0xFF) / 255.0f,
			     .a = a };
}

static void
gfx_paint_rect (struct gfx_painter *p, enum gfx_quad_kind kind,
		float x, float y, float width, float height,
		unsigned long color, float a)
{
  if (width <= 0 || height <= 0)
    return;
  struct gfx_quad q = gfx_colored_quad (kind, color, a);
  for (int i = 0; i < 4; i++)
    {
      q.x[i] = corner_x[i] ? x + width : x;
      q.y[i] = corner_y[i] ? y + height : y;
    }
  p->draw (p->data, &q);
}

/* Paint the inner T pixels along the edges of the rect.  */
static void
gfx_paint_outline (struct gfx_painter *p, float x, float y,
		   float width, float height, float t, unsigned long color,
		   float a)
{
  gfx_paint_rect (p, GFX_QUAD_COLOR, x, y, width, t, color, a);
  gfx_paint_rect (p, GFX_QUAD_COLOR, x, y + height - t, width, t, color, a);
  gfx_paint_rect (p, GFX_QUAD_COLOR, x, y + t, t, height - 2 * t, color, a);
  gfx_paint_rect (p, GFX_QUAD_COLOR, x + width - t, y + t, t, height - 2 * t,
		  color, a);
}

/* Paint the border of S in its round corners.  */
static void
gfx_paint_corners (struct gfx_painter *p, const struct gfx_scene *s)
{
  struct gfx_quad q = { .kind = GFX_QUAD_CORNER, .a = 1 };
  for (int i = 0; i < 4; i++)
    {
      float x = corner_x[i] * s->width, y = corner_y[i] * s->height;
      q.x[0] = q.x[3] = x;
      q.y[0] = q.y[1] = y;
      q.x[1] = q.x[2] = x + (corner_x[i] ? -1 : 1) * s->corner_radius;
      q.y[2] = q.y[3] = y + (corner_y[i] ? -1 : 1) * s->corner_radius;
      p->draw (p->data, &q);
    }
}

/* Paint the round corners of the windows of S, or else the straight part of
   their borders.  */
static void
gfx_paint_windows (struct gfx_painter *p, const struct gfx_scene *s,
		   bool corners)
{
  for (int i = 0; i < s->window_count; i++)
    {
      struct gfx_rect r = s->windows[i];
      bool marked = i == s->window_marked;
      unsigned long color = marked ? s->border_color : s->outline_color;
      int most = min (r.width, r.height) / 2;
      float radius = min (s->window_radius, most);
      float t = marked || s->outline ? min (s->border_width, most) : 0;
      float x0 = r.x, x1 = x0 + r.width, y0 = r.y, y1 = y0 + r.height;
      if (!corners)
	{
	  float width = r.width - 2 * radius, height = r.height - 2 * radius;
	  gfx_paint_rect (p, GFX_QUAD_COLOR, x0 + radius, y0, width, t,
			  color, 1);
	  gfx_paint_rect (p, GFX_QUAD_COLOR, x0 + radius, y1 - t, width, t,
			  color, 1);
	  gfx_paint_rect (p, GFX_QUAD_COLOR, x0, y0 + radius, t, height,
			  color, 1);
	  gfx_paint_rect (p, GFX_QUAD_COLOR, x1 - t, y0 + radius, t, height,
			  color, 1);
	  continue;
	}
      struct gfx_quad q = gfx_colored_quad (GFX_QUAD_WINDOW_CORNER, color,
					    t > 0 ? 1 : 0);
      for (int j = 0; j < 4 && radius > 0; j++)
	{
	  float x = corner_x[j] ? x1 : x0, y = corner_y[j] ? y1 : y0;
	  q.x[0] = q.x[3] = x;
	  q.y[0] = q.y[1] = y;
	  q.x[1] = q.x[2] = x + (corner_x[j] ? -1 : 1) * radius;
	  q.y[2] = q.y[3] = y + (corner_y[j] ? -1 : 1) * radius;
	  p->draw (p->data, &q);
	}
    }
}

/* Paint a ring around X, Y between the radii INNER and OUTER.  */
static void
gfx_paint_ring (struct gfx_painter *p, float x, float y,
		float inner, float outer, unsigned long color, float a)
{
  enum { SEGMENTS = 48 };
  struct gfx_quad q = gfx_colored_quad (GFX_QUAD_COLOR, color, a);
  for (int i = 0; i <= SEGMENTS; i++)
    {
      float angle = 2 * (float) M_PI * i / SEGMENTS;
      float ux = cosf (angle), uy = sinf (angle);
      q.x[0] = q.x[3];
      q.y[0] = q.y[3];
      q.x[1] = q.x[2];
      q.y[1] = q.y[2];
      q.x[2] = x + ux * outer;
      q.y[2] = y + uy * outer;
      q.x[3] = x + ux * inner;
      q.y[3] = y + uy * inner;
      if (i > 0)
	p->draw (p->data, &q);
    }
}

static void
gfx_paint_trail (struct gfx_painter *p, struct gfx_animator *a)
{
  int count = min (a->trail_count, gfx_settings.trail_length);
  for (int i = 0; i < count; i++)
    {
      int slot = (a->trail_head + i) % GFX_TRAIL_MAX;
      /* The trail gets fainter and narrower toward its end, and all of
	 it fades with time.  */
      float pos = (float) (i + 1) / count;
      float life = 1 - min (a->trail_age[slot] / TRAIL_LIFETIME, 1.0f);
      float scale = 0.35f + 0.55f * pos;
      float width = a->width * scale, height = a->height * scale;
      gfx_paint_rect (p, GFX_QUAD_COLOR,
		      a->trail_x[slot] + (a->width - width) * 0.5f,
		      a->trail_y[slot] + (a->height - height) * 0.5f,
		      width, height, a->color, pos * life * life * 0.5f);
    }
}

/* Paint the smear, and the cursor as redisplay drew it on top.  */
static void
gfx_paint_smear (struct gfx_painter *p, struct gfx_animator *a)
{
  struct gfx_quad q = gfx_colored_quad (GFX_QUAD_COLOR, a->color, 1);
  for (int i = 0; i < 4; i++)
    {
      q.x[i] = a->smear_x[i];
      q.y[i] = a->smear_y[i];
    }
  p->draw (p->data, &q);
  gfx_paint_rect (p, GFX_QUAD_TARGET, a->x, a->y, a->width, a->height, 0, 1);
}

/* Paint the cursor of the shape STYLE on its way to its cell at the time
   NOW.  Redisplay drew it in the cell, where it shows as far as it has
   arrived.  */
static void
gfx_paint_slide (struct gfx_painter *p, const struct gfx_animator *a,
		 int style, double now)
{
  float cell_x0 = a->x, cell_x1 = cell_x0 + a->width;
  float cell_y0 = a->y, cell_y1 = cell_y0 + a->height;
  struct gfx_quad cell = {
    .kind = GFX_QUAD_CELL, .r = cell_x0, .g = cell_y0, .a = 1,
    .x = { cell_x0, cell_x1, cell_x1, cell_x0 },
    .y = { cell_y0, cell_y0, cell_y1, cell_y1 },
  };
  p->draw (p->data, &cell);

  float x0, y0, width, height;
  gfx_slide_place (a, now, &x0, &y0, &width, &height);
  float x1 = x0 + width, y1 = y0 + height;
  float in_x0 = max (x0, min (x1, cell_x0)), in_x1 = max (x0, min (x1, cell_x1));
  float in_y0 = max (y0, min (y1, cell_y0)), in_y1 = max (y0, min (y1, cell_y1));

  /* What is above and below the cell, and what is beside it.  The rows of
     pixels next to the cell have the background of the other lines.  */
  bool box = style == 0;
  enum gfx_quad_kind kind = box ? GFX_QUAD_TEXT : GFX_QUAD_COLOR;
  gfx_paint_rect (p, kind, x0, y0, width, in_y0 - y0, a->color,
		  box ? cell_y0 - 0.5f : 1);
  gfx_paint_rect (p, kind, x0, in_y1, width, y1 - in_y1, a->color,
		  box ? cell_y1 : 1);
  gfx_paint_rect (p, kind, x0, in_y0, in_x0 - x0, in_y1 - in_y0, a->color,
		  box ? cell_y0 : 1);
  gfx_paint_rect (p, kind, in_x1, in_y0, x1 - in_x1, in_y1 - in_y0, a->color,
		  box ? cell_y0 : 1);
  gfx_paint_rect (p, GFX_QUAD_TARGET, in_x0, in_y0, in_x1 - in_x0,
		  in_y1 - in_y0, 0, 1);
}

static void
gfx_paint_cursor (struct gfx_painter *p, struct gfx_animator *a)
{
  enum gfx_cursor_mode mode = gfx_settings.cursor_mode;

  if (!a->hidden && mode == GFX_CURSOR_TORPEDO)
    gfx_paint_trail (p, a);

  if (a->opacity > 0 && gfx_overlay_cursor_p ())
    {
      if (mode == GFX_CURSOR_HOLLOW && a->width > 2 && a->height > 2)
	gfx_paint_outline (p, a->x, a->y, a->width, a->height, 1, a->color,
			   a->opacity);
      else
	{
	  bool spring = mode == GFX_CURSOR_SPRING;
	  gfx_paint_rect (p, GFX_QUAD_COLOR,
			  spring ? a->spring_x.pos : a->x,
			  spring ? a->spring_y.pos : a->y,
			  (mode == GFX_CURSOR_BEAM
			   ? min (a->width, 2) : a->width),
			  a->height, a->color, a->opacity);
	}
    }

  if (!a->hidden && mode == GFX_CURSOR_SMEAR && a->smearing
      && a->width > 0 && a->height > 0)
    gfx_paint_smear (p, a);

  for (int i = 0; i < a->particle_count; i++)
    {
      struct gfx_particle *e = &a->particles[i];
      float opacity = (1 - e->age) * (1 - e->age);
      if (e->growth > 0)
	gfx_paint_ring (p, e->x, e->y, max (e->radius - e->size, 0),
			e->radius, e->color, opacity);
      else
	{
	  float size = e->size * (1 - e->age * 0.5f);
	  gfx_paint_rect (p, GFX_QUAD_COLOR, e->x - size / 2,
			  e->y - size / 2, size, size, e->color, opacity);
	}
    }
}

void
gfx_comp_draw (struct gfx_comp *c, double now,
	       void (*draw) (void *data, const struct gfx_quad *quad),
	       void *data)
{
  struct gfx_scene *s = &c->scene;
  struct gfx_painter painter = { draw, data }, *p = &painter;

  /* The rest goes on top, as it does on a cursor at rest.  */
  if (gfx_settings.animations && c->animator.slide_start > 0
      && !c->animator.hidden)
    gfx_paint_slide (p, &c->animator, s->cursor.style, now);

  float old = gfx_fade_opacity (s, now);
  c->fading = old > 0;
  bool corners = s->corner_radius > 0 && s->corner_width > 0;
  /* What the frame appears over hides its border, too.  */
  bool appears = s->fade_in && old > 0;
  if (corners && appears)
    gfx_paint_corners (p, s);
  if (old > 0 && s->fade_cursor)
    gfx_paint_rect (p, GFX_QUAD_SNAPSHOT, s->cursor.x, s->cursor.y,
		    s->cursor.width, s->cursor.height, 0, old);
  else if (old > 0)
    gfx_paint_rect (p, GFX_QUAD_SNAPSHOT, 0, 0, s->width, s->height, 0, old);

  if (s->dim > 0 && s->window_count > 0 && s->window_marked >= 0)
    {
      /* What is between the windows is not dimmed.  */
      for (int i = 0; i < s->window_count; i++)
	if (i != s->window_marked)
	  {
	    struct gfx_rect r = s->windows[i];
	    gfx_paint_rect (p, GFX_QUAD_COLOR, r.x, r.y, r.width, r.height,
			    s->dim_color, s->dim);
	  }
    }
  else if (s->dim > 0 && !gfx_rect_empty_p (s->lit)
	   && !gfx_rect_empty_p (s->dimmed))
    {
      /* The rows above and below the selected window, and what is beside
	 it.  */
      int x0 = s->dimmed.x, x1 = x0 + s->dimmed.width;
      int y0 = s->dimmed.y, y1 = y0 + s->dimmed.height;
      int lit_x0 = max (x0, s->lit.x), lit_y0 = max (y0, s->lit.y);
      int lit_x1 = min (x1, s->lit.x + s->lit.width);
      int lit_y1 = min (y1, s->lit.y + s->lit.height);
      if (lit_x0 < lit_x1 && lit_y0 < lit_y1)
	{
	  gfx_paint_rect (p, GFX_QUAD_COLOR, x0, y0, x1 - x0, lit_y0 - y0,
			  s->dim_color, s->dim);
	  gfx_paint_rect (p, GFX_QUAD_COLOR, x0, lit_y1, x1 - x0, y1 - lit_y1,
			  s->dim_color, s->dim);
	  gfx_paint_rect (p, GFX_QUAD_COLOR, x0, lit_y0, lit_x0 - x0,
			  lit_y1 - lit_y0, s->dim_color, s->dim);
	  gfx_paint_rect (p, GFX_QUAD_COLOR, lit_x1, lit_y0, x1 - lit_x1,
			  lit_y1 - lit_y0, s->dim_color, s->dim);
	}
    }

  /* The flash fades out fast at first.  */
  c->flashing = false;
  if (s->flash_duration > 0 && !gfx_rect_empty_p (s->flash))
    {
      float t = (now - s->flash_start) / s->flash_duration;
      if (t < 1)
	{
	  c->flashing = true;
	  gfx_paint_rect (p, GFX_QUAD_COLOR, s->flash.x, s->flash.y,
			  s->flash.width, s->flash.height, s->flash_color,
			  s->flash_opacity * (1 - t) * (1 - t));
	}
    }

  gfx_paint_windows (p, s, false);
  if (s->window_marked < 0
      && s->border_width > 0 && !gfx_rect_empty_p (s->border))
    {
      struct gfx_rect b = s->border;
      gfx_paint_outline (p, b.x, b.y, b.width, b.height,
			 min (s->border_width, min (b.width, b.height) / 2.0f),
			 s->border_color, 1);
    }

  if (gfx_settings.animations)
    gfx_paint_cursor (p, &c->animator);

  /* A cursor can reach into a corner, too.  */
  gfx_paint_windows (p, s, true);
  if (corners && !appears)
    gfx_paint_corners (p, s);
}


/* The latency log.  */

enum { LATENCY_SAMPLES = 4096 };

/* An input event that no render cycle has shown after this many seconds
   is dropped instead of being charged to a later one.  */
static const double LATENCY_STALE = 1;

static pthread_mutex_t latency_mutex = PTHREAD_MUTEX_INITIALIZER;

/* These are guarded by latency_mutex.  */
static bool latency_on;
static struct gfx_latency_sample latency_ring[LATENCY_SAMPLES];
static unsigned latency_count;	/* samples stored since the last read */

/* The time of the oldest input event not yet charged to a render cycle,
   or 0.  It belongs to the thread that draws.  */
static double latency_input;

bool
gfx_latency_on_p (void)
{
  pthread_mutex_lock (&latency_mutex);
  bool on = latency_on;
  pthread_mutex_unlock (&latency_mutex);
  return on;
}

void
gfx_latency_log (bool on)
{
  if (on == gfx_latency_on_p ())
    return;
  if (gfx_drv && gfx_drv->watch_input)
    gfx_drv->watch_input (on);
  latency_input = 0;
  pthread_mutex_lock (&latency_mutex);
  latency_count = 0;
  latency_on = on;
  pthread_mutex_unlock (&latency_mutex);
}

void
gfx_latency_note_input (double t)
{
  if (gfx_latency_on_p ()
      && (latency_input == 0 || t - latency_input > LATENCY_STALE))
    latency_input = t;
}

void
gfx_comp_drawn (struct gfx_comp *c)
{
  if (!gfx_latency_on_p ())
    return;
  double now = gfx_drv->now ();
  if (c->next.latency_draw == 0)
    c->next.latency_draw = now;
  if (c->next.latency_input == 0)
    {
      if (now - latency_input <= LATENCY_STALE)
	c->next.latency_input = latency_input;
      latency_input = 0;
    }
}

void
gfx_latency_record (const struct gfx_latency_sample *s)
{
  pthread_mutex_lock (&latency_mutex);
  if (latency_on)
    latency_ring[latency_count++ % LATENCY_SAMPLES] = *s;
  pthread_mutex_unlock (&latency_mutex);
}

int
gfx_latency_take_samples (struct gfx_latency_sample **out)
{
  struct gfx_latency_sample *v = xmalloc (sizeof latency_ring);
  pthread_mutex_lock (&latency_mutex);
  int n = min (latency_count, LATENCY_SAMPLES);
  for (int i = 0; i < n; i++)
    v[i] = latency_ring[(latency_count - n + i) % LATENCY_SAMPLES];
  latency_count = 0;
  pthread_mutex_unlock (&latency_mutex);
  *out = v;
  return n;
}

#endif /* HAVE_MTL || HAVE_GFX_GL */
