/* Notifications on macOS.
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

/* `ns-notifications-notify' posts through UNUserNotificationCenter.  The
   work that waits for the framework runs on a queue of its own; what the
   user does with a notification comes back to the main thread as a
   NOTIFICATION_EVENT, whose handler calls the Lisp function.  */

#include <config.h>

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdlib.h>
#include <sys/file.h>
#include <unistd.h>

#include "lisp.h"
#include "blockinput.h"
#include "termhooks.h"
#include "nsterm.h"

#import <UserNotifications/UserNotifications.h>

/* The functions to call for the notifications of this session, a list
   with elements (ID SERIAL ON-ACTION ON-REPLY ON-CLOSE), newest first.
   SERIAL is the number of the post: when a notification is replaced, an
   event of the old one can still arrive.  */
static Lisp_Object ns_notifications;

/* How many elements the list keeps.  Nothing tells that a notification
   is gone unless the user acts on it.  */
enum { MAX_NOTIFICATIONS = 256 };

/* The last ID, and the number of posts.  */
static EMACS_INT ns_last_notification;
static long long ns_notification_posts;

/* The identifiers of the requests of this session are SESSION.ID.SERIAL.
   A notification outlives the session that posted it.  */
static NSString *ns_notification_session;

/* All posting and removing runs on this serial queue, in the order of
   the calls.  It is suspended until the user has been asked for the
   permission, because the framework rejects what is posted before.  */
static dispatch_queue_t ns_notification_queue;

/* The work on the queue, and the posts that the framework has not
   answered yet.  */
static dispatch_group_t ns_notification_group;

/* The request identifier of the last post for an ID.  Used only on
   ns_notification_queue, like the next one.  */
static NSMutableDictionary<NSString *, NSString *> *ns_posted;

/* The categories of the last posts, oldest first.  The framework lists a
   notification as delivered only a moment after it was posted; until then
   this says that its category is in use.  */
static NSMutableArray<UNNotificationCategory *> *ns_recent_categories;

/* The number of registered categories at which unused ones are dropped,
   and the number of recent ones that are kept in any case.  */
enum { MAX_CATEGORIES = 64, RECENT_CATEGORIES = 16 };


/* Let Emacs apply the first element of CALL to the others.  Called on the
   main thread.  */

static void
ns_notification_call (Lisp_Object call)
{
  struct input_event event;

  EVENT_INIT (event);
  event.kind = NOTIFICATION_EVENT;
  event.arg = call;
  ns_store_event (&event);
}

/* Show a message about the text FORMAT, into which ARG is put unless it
   is nil.  Can be called on any thread.  */

static void
ns_notification_message (const char *format, NSString *arg)
{
  dispatch_async (dispatch_get_main_queue (), ^{
      Lisp_Object args = arg ? list1 ([arg lispString]) : Qnil;
      ns_notification_call (Fcons (Qmessage,
				   Fcons (build_string (format), args)));
    });
}

/* Handle ACTION of the user on the notification with the request
   identifier IDENT.  TEXT is what was entered as a reply.  Called on the
   main thread.  */

static void
ns_notification_response (NSString *ident, NSString *action, NSString *text)
{
  NSArray<NSString *> *parts = [ident componentsSeparatedByString: @"."];
  if ([parts count] != 3
      || ![[parts objectAtIndex: 0] isEqualToString: ns_notification_session])
    return;

  Lisp_Object id = make_int ([[parts objectAtIndex: 1] longLongValue]);
  Lisp_Object entry = assq_no_quit (id, ns_notifications);
  if (NILP (entry)
      || !BASE_EQ (Fnth (make_fixnum (1), entry),
		   make_int ([[parts objectAtIndex: 2] longLongValue])))
    return;
  ns_notifications = Fdelq (entry, ns_notifications);

  Lisp_Object function, arg;
  if (text)
    {
      function = Fnth (make_fixnum (3), entry);
      arg = [text lispString];
    }
  else if ([action isEqualToString: UNNotificationDismissActionIdentifier])
    {
      function = Fnth (make_fixnum (4), entry);
      arg = Qdismissed;
    }
  else
    {
      function = Fnth (make_fixnum (2), entry);
      arg = ([action isEqualToString: UNNotificationDefaultActionIdentifier]
	     ? build_string ("default")
	     /* See ns_notification_category.  */
	     : [[action substringFromIndex: 1] lispString]);
    }
  if (!NILP (function))
    ns_notification_call (list4 (Qns_notifications__call, function, id, arg));
}

@interface EmacsNotificationDelegate : NSObject <UNUserNotificationCenterDelegate>
@end

@implementation EmacsNotificationDelegate

- (void)userNotificationCenter: (UNUserNotificationCenter *)center
       willPresentNotification: (UNNotification *)notification
	 withCompletionHandler: (void (^) (UNNotificationPresentationOptions))handler
{
  UNNotificationContent *content = [[notification request] content];
  BOOL quiet = [[[content userInfo] objectForKey: @"quiet"] boolValue];

  if (@available (macOS 11.0, *))
    handler (quiet
	     ? UNNotificationPresentationOptionList
	     : (UNNotificationPresentationOptionBanner
		| UNNotificationPresentationOptionList
		| UNNotificationPresentationOptionSound));
  else
    handler (quiet
	     ? UNNotificationPresentationOptionNone
	     : (UNNotificationPresentationOptionAlert
		| UNNotificationPresentationOptionSound));
}

- (void)userNotificationCenter: (UNUserNotificationCenter *)center
didReceiveNotificationResponse: (UNNotificationResponse *)response
	 withCompletionHandler: (void (^) (void))handler
{
  NSString *ident = [[[response notification] request] identifier];
  NSString *action = [response actionIdentifier];
  NSString *text = nil;

  if ([response isKindOfClass: [UNTextInputNotificationResponse class]])
    text = [(UNTextInputNotificationResponse *) response userText];
  dispatch_async (dispatch_get_main_queue (), ^{
      ns_notification_response (ident, action, text);
    });
  handler ();
}

@end


/* The answer to a question to the notification center, autoreleased, or
   nil if there is none within a few seconds.  START gets the block to use
   as the completion handler of the question.  Not to be called in a
   completion handler, because that holds up all other answers.  */

static id
ns_await (void (^start) (void (^) (id)))
{
  dispatch_semaphore_t done = dispatch_semaphore_create (0);
  NSMutableArray *answer = [NSMutableArray array];

  start (^(id value) {
      @synchronized (answer)
	{
	  if (value)
	    [answer addObject: value];
	}
      dispatch_semaphore_signal (done);
    });
  dispatch_semaphore_wait (done, dispatch_time (DISPATCH_TIME_NOW,
						5 * NSEC_PER_SEC));
  dispatch_release (done);
  @synchronized (answer)
    {
      return [[[answer firstObject] retain] autorelease];
    }
}

/* Return a category with the buttons ACTIONS (KEY, TITLE, ...), with a
   text field if REPLY, its placeholder, is not nil, and which reports if
   the user dismisses the notification if DISMISS.  Return nil if none is
   needed.  All processes of Emacs.app share one set of categories, so the
   identifier is made from the contents.  */

static UNNotificationCategory *
ns_notification_category (NSArray<NSString *> *actions, NSString *reply,
			  BOOL dismiss)
{
  if (![actions count] && !reply && !dismiss)
    return nil;

  /* The first character of a key keeps it apart from the identifier of
     the text field and those of the framework.  */
  NSMutableArray<NSString *> *keys = [NSMutableArray array];
  NSMutableArray<NSString *> *titles = [NSMutableArray array];
  for (NSUInteger i = 0; i + 1 < [actions count]; i += 2)
    {
      [keys addObject: [@"=" stringByAppendingString:
				   [actions objectAtIndex: i]]];
      [titles addObject: [actions objectAtIndex: i + 1]];
    }

  NSData *json
    = [NSJSONSerialization
	dataWithJSONObject: @[keys, titles,
			      reply ? reply : (id) [NSNull null],
			      [NSNumber numberWithBool: dismiss]]
		   options: 0 error: NULL];
  NSString *ident
    = [[[NSString alloc] initWithData: json
			     encoding: NSUTF8StringEncoding] autorelease];
  NSMutableArray *list = [NSMutableArray array];

  for (NSUInteger i = 0; i < [keys count]; i++)
    [list addObject:
	    [UNNotificationAction
	      actionWithIdentifier: [keys objectAtIndex: i]
			     title: [titles objectAtIndex: i]
			   options: UNNotificationActionOptionNone]];
  if (reply)
    [list addObject:
	    [UNTextInputNotificationAction
	      actionWithIdentifier: @"reply"
			     title: @"Reply"
			   options: UNNotificationActionOptionNone
	      textInputButtonTitle: @"Send"
	      textInputPlaceholder: reply]];
  return [UNNotificationCategory
	   categoryWithIdentifier: ident
			  actions: list
		intentIdentifiers: @[]
			  options:
	     (dismiss ? UNNotificationCategoryOptionCustomDismissAction
	      : UNNotificationCategoryOptionNone)];
}

static NSSet<UNNotificationCategory *> *
ns_registered_categories (UNUserNotificationCenter *center)
{
  return ns_await (^(void (^answer) (id)) {
      [center getNotificationCategoriesWithCompletionHandler: answer];
    });
}

static BOOL
ns_has_category (NSSet<UNNotificationCategory *> *categories, NSString *ident)
{
  return [[categories valueForKey: @"identifier"] containsObject: ident];
}

/* Add CATEGORY to the registered ones unless it is there, with the other
   recent ones, and return whether it is registered.  When there are many,
   drop those that no delivered notification and no recent post uses.  */

static BOOL
ns_add_category (UNUserNotificationCenter *center,
		 UNNotificationCategory *category)
{
  NSSet<UNNotificationCategory *> *registered
    = ns_registered_categories (center);

  if (!registered)
    return NO;
  if (ns_has_category (registered, [category identifier]))
    return YES;

  if ([registered count] >= MAX_CATEGORIES)
    {
      NSArray<UNNotification *> *delivered
	= ns_await (^(void (^answer) (id)) {
	    [center
	      getDeliveredNotificationsWithCompletionHandler: answer];
	  });
      if (delivered)
	{
	  NSMutableSet<NSString *> *used = [NSMutableSet set];
	  for (UNNotification *notification in delivered)
	    {
	      NSString *ident = [[[notification request] content]
				  categoryIdentifier];
	      if (ident)
		[used addObject: ident];
	    }
	  registered = [registered objectsPassingTest:
				     ^BOOL (UNNotificationCategory *c,
					    BOOL *stop) {
	      return [used containsObject: [c identifier]];
	    }];
	}
    }
  [center setNotificationCategories:
	    [registered setByAddingObjectsFromArray: ns_recent_categories]];
  /* The answer to this question comes after the update, which the next
     process with the lock has to see.  */
  return ns_has_category (ns_registered_categories (center),
			  [category identifier]);
}

/* Register CATEGORY and return whether that worked.  Without it, macOS
   shows no buttons.  The framework can only replace all categories of
   Emacs.app at once, so a lock keeps several processes from undoing each
   other's changes.  A process that holds it for seconds hangs, and is not
   waited for.  */

static BOOL
ns_register_category (UNUserNotificationCenter *center,
		      UNNotificationCategory *category)
{
  if (!ns_recent_categories)
    ns_recent_categories = [[NSMutableArray alloc] init];
  [ns_recent_categories removeObject: category];
  [ns_recent_categories addObject: category];
  if ([ns_recent_categories count] > RECENT_CATEGORIES)
    [ns_recent_categories removeObjectAtIndex: 0];

  NSString *path
    = [NSTemporaryDirectory () stringByAppendingPathComponent:
				 @"emacs-notifications.lock"];
  int fd = open ([path fileSystemRepresentation],
		 O_RDWR | O_CREAT | O_CLOEXEC, 0600);
  for (int i = 0; fd >= 0 && i < 100 && flock (fd, LOCK_EX | LOCK_NB); i++)
    usleep (50000);
  BOOL registered = ns_add_category (center, category);
  if (fd >= 0)
    close (fd);
  return registered;
}

/* Remove the notification with the Lisp ID.  Runs on
   ns_notification_queue.  */

static void
ns_remove_notification (UNUserNotificationCenter *center, NSString *id)
{
  NSString *ident = [[[ns_posted objectForKey: id] retain] autorelease];

  if (ident)
    {
      [ns_posted removeObjectForKey: id];
      [center removePendingNotificationRequestsWithIdentifiers: @[ident]];
      [center removeDeliveredNotificationsWithIdentifiers: @[ident]];
    }
}

/* Return an attachment with the image in the file PATH.  If that fails,
   return nil and set *ERROR if there is something to report.  The
   framework moves the file away when the notification is posted, so it
   gets a copy, *COPY.  */

static UNNotificationAttachment *
ns_notification_image (NSString *path, NSURL **copy, NSError **error)
{
  NSFileManager *files = [NSFileManager defaultManager];
  NSURL *file = [[NSURL fileURLWithPath: path] URLByResolvingSymlinksInPath];
  /* The extension says what type the image has.  */
  NSString *ext = ([[path pathExtension] length]
		   ? [path pathExtension] : [file pathExtension]);
  NSURL *tmp
    = [[NSURL fileURLWithPath: NSTemporaryDirectory ()]
	URLByAppendingPathComponent:
	  [@"emacs-notification-" stringByAppendingString:
	      [[NSUUID UUID] UUIDString]]];

  if ([ext length])
    tmp = [tmp URLByAppendingPathExtension: ext];

  NSNumber *regular = nil;
  if (![file getResourceValue: &regular forKey: NSURLIsRegularFileKey
			error: error]
      || ![regular boolValue])
    return nil;
  if (![files copyItemAtURL: file toURL: tmp error: error])
    {
      [files removeItemAtURL: tmp error: NULL];
      return nil;
    }

  UNNotificationAttachment *attachment
    = [UNNotificationAttachment attachmentWithIdentifier: @"image"
						     URL: tmp
						 options: nil
						   error: error];
  if (attachment)
    *copy = tmp;
  else
    [files removeItemAtURL: tmp error: NULL];
  return attachment;
}

/* Return whether Emacs runs from an app bundle, also through a symbolic
   link.  Without one, the notification center throws an exception that
   cannot be caught.  */

static bool
ns_in_app_bundle (void)
{
  char path[PATH_MAX], real[PATH_MAX];
  uint32_t size = sizeof path;

  if (_NSGetExecutablePath (path, &size) || !realpath (path, real))
    return false;

  NSString *dir = [[NSString stringWithUTF8String: real]
		    stringByDeletingLastPathComponent];
  if (![dir hasSuffix: @"/Contents/MacOS"])
    return false;
  NSString *app = [[dir stringByDeletingLastPathComponent]
		    stringByDeletingLastPathComponent];
  return [[NSBundle bundleWithPath: app] bundleIdentifier] != nil;
}

/* Prepare the notification center, and ask the user for the permission
   if that has not happened yet.  */

static void
ns_open_notification_center (void)
{
  check_window_system (NULL);
  if (ns_notification_queue)
    return;
  if (!ns_in_app_bundle ())
    error ("Notifications need Emacs to run from its app bundle");

  ns_notification_session = [[[NSUUID UUID] UUIDString] retain];
  ns_posted = [[NSMutableDictionary alloc] init];
  ns_notification_group = dispatch_group_create ();
  ns_notification_queue
    = dispatch_queue_create ("org.gnu.Emacs.notifications",
			     DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL);

  UNUserNotificationCenter *center
    = [UNUserNotificationCenter currentNotificationCenter];
  /* The center does not retain its delegate.  */
  [center setDelegate: [[EmacsNotificationDelegate alloc] init]];
  dispatch_suspend (ns_notification_queue);
  [center requestAuthorizationWithOptions: (UNAuthorizationOptionAlert
					    | UNAuthorizationOptionSound)
			completionHandler: ^(BOOL granted, NSError *error) {
      dispatch_resume (ns_notification_queue);
    }];
}

/* Wait until what was posted has reached the notification center, but not
   for long.  Called before Emacs exits.  */

void
ns_flush_notifications (void)
{
  if (ns_notification_group)
    dispatch_group_wait (ns_notification_group,
			 dispatch_time (DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
}


DEFUN ("ns-notifications-notify", Fns_notifications_notify,
       Sns_notifications_notify, 0, MANY, 0,
       doc: /* Display a notification and return its ID, an integer.
ARGS are keywords followed by values.  These keywords are understood:

  :title	The title, a string.
  :body		The text, a string.
  :replaces-id	The ID of a previous notification to replace.
  :urgency	If this is `low', the notification makes no sound and is
		only shown in the Notification Center.
  :sound	The sound to play: t for the default sound, or the name of
		a sound of the system or the user, such as "Glass".
  :image-path	The name of a file with an image to show.
  :actions	A list of the form (KEY TITLE KEY TITLE ...) of strings.
		There is a button with TITLE for each KEY other than
		"default", which stands for the notification itself.
  :reply	A string.  If this is non-nil, the user can enter a reply,
		and the string is shown as long as the reply is empty.
  :on-action	A function to call with the ID and the KEY when the user
		clicks on a button, or on the notification itself.
		See `ns-notifications-show-buffer'.
  :on-reply	A function to call with the ID and the reply.
  :on-close	A function to call with the ID and the symbol `dismissed'
		when the user dismisses the notification.

At most one of the functions is called for a notification, and only in
the Emacs session that posted it.

macOS asks the user for the permission before it displays the first
notification of Emacs.  Emacs has to run from its app bundle and to use
the window system.
usage: (ns-notifications-notify &rest ARGS)  */)
  (ptrdiff_t nargs, Lisp_Object *args)
{
  Lisp_Object title = Qnil, body = Qnil, replaces_id = Qnil;
  Lisp_Object urgency = Qnil, sound = Qnil, image = Qnil;
  Lisp_Object actions = Qnil, reply = Qnil;
  Lisp_Object on_action = Qnil, on_reply = Qnil, on_close = Qnil;

  if (nargs & 1)
    error ("Odd number of arguments in call to `ns-notifications-notify'");

  for (ptrdiff_t i = 0; i < nargs; i += 2)
    {
      Lisp_Object key = args[i], value = args[i + 1];

      if (EQ (key, QCtitle))
	title = value;
      else if (EQ (key, QCbody))
	body = value;
      else if (EQ (key, QCreplaces_id))
	replaces_id = value;
      else if (EQ (key, QCurgency))
	urgency = value;
      else if (EQ (key, QCsound))
	sound = value;
      else if (EQ (key, QCimage_path))
	image = value;
      else if (EQ (key, QCactions))
	actions = value;
      else if (EQ (key, QCreply))
	reply = value;
      else if (EQ (key, QCon_action))
	on_action = value;
      else if (EQ (key, QCon_reply))
	on_reply = value;
      else if (EQ (key, QCon_close))
	on_close = value;
    }

  if (!NILP (title))
    CHECK_STRING (title);
  if (!NILP (body))
    CHECK_STRING (body);
  if (!NILP (replaces_id))
    CHECK_FIXNAT (replaces_id);
  if (!NILP (reply))
    CHECK_STRING (reply);
  if (!NILP (image))
    {
      CHECK_STRING (image);
      image = Fexpand_file_name (image, Qnil);
    }

  NSMutableArray<NSString *> *buttons = [NSMutableArray array];
  Lisp_Object tail = actions;
  for (; CONSP (tail) && CONSP (XCDR (tail)); tail = XCDR (XCDR (tail)))
    {
      Lisp_Object key = XCAR (tail), label = XCAR (XCDR (tail));

      CHECK_STRING (key);
      CHECK_STRING (label);
      if (strcmp (SSDATA (key), "default"))
	{
	  [buttons addObject: [NSString stringWithLispString: key]];
	  [buttons addObject: [NSString stringWithLispString: label]];
	}
    }
  CHECK_LIST_END (tail, actions);

  ns_open_notification_center ();

  UNMutableNotificationContent *content
    = [[[UNMutableNotificationContent alloc] init] autorelease];
  BOOL quiet = EQ (urgency, Qlow);

  if (!NILP (title))
    [content setTitle: [NSString stringWithLispString: title]];
  if (!NILP (body))
    [content setBody: [NSString stringWithLispString: body]];
  if (STRINGP (sound))
    [content setSound:
	       [UNNotificationSound
		 soundNamed: [NSString stringWithLispString: sound]]];
  else if (!NILP (sound))
    [content setSound: [UNNotificationSound defaultSound]];
  [content setUserInfo: @{@"quiet": [NSNumber numberWithBool: quiet]}];
  if (@available (macOS 12.0, *))
    if (quiet)
      [content setInterruptionLevel: UNNotificationInterruptionLevelPassive];

  UNNotificationCategory *category
    = ns_notification_category (buttons,
				(NILP (reply) ? nil
				 : [NSString stringWithLispString: reply]),
				!NILP (on_close));
  if (category)
    [content setCategoryIdentifier: [category identifier]];

  NSURL *copy = nil;
  if (!NILP (image))
    {
      NSError *err = nil;
      UNNotificationAttachment *attachment
	= ns_notification_image ([NSString stringWithLispString: image],
				 &copy, &err);
      if (!attachment)
	xsignal2 (Qfile_error,
		  (err ? [[err localizedDescription] lispString]
		   : build_string ("Cannot use the image")),
		  image);
      [content setAttachments: @[attachment]];
    }

  EMACS_INT id = (NILP (replaces_id) ? ns_last_notification + 1
		  : XFIXNAT (replaces_id));
  ns_last_notification = max (ns_last_notification, id);
  /* Each post has an identifier of its own: the framework drops both
     notifications if one is posted with the identifier of another that is
     not delivered yet or was just removed.  */
  long long serial = ++ns_notification_posts;
  NSString *key = [NSString stringWithFormat: @"%lld", (long long) id];
  NSString *ident = [NSString stringWithFormat: @"%@.%@.%lld",
			      ns_notification_session, key, serial];
  UNNotificationRequest *request
    = [UNNotificationRequest requestWithIdentifier: ident
					   content: content
					   trigger: nil];

  Lisp_Object lisp_id = make_fixnum (id);
  ns_notifications = Fdelq (assq_no_quit (lisp_id, ns_notifications),
			    ns_notifications);
  if (!NILP (on_action) || !NILP (on_reply) || !NILP (on_close))
    {
      ns_notifications = Fcons (list5 (lisp_id, make_int (serial),
				       on_action, on_reply, on_close),
				ns_notifications);
      Lisp_Object last = Fnthcdr (make_fixnum (MAX_NOTIFICATIONS - 1),
				  ns_notifications);
      if (CONSP (last))
	XSETCDR (last, Qnil);
    }

  dispatch_group_async (ns_notification_group, ns_notification_queue, ^{
      UNUserNotificationCenter *center
	= [UNUserNotificationCenter currentNotificationCenter];

      BOOL registered = !category || ns_register_category (center, category);
      ns_remove_notification (center, key);
      [ns_posted setObject: ident forKey: key];
      dispatch_group_enter (ns_notification_group);
      [center addNotificationRequest: request
	       withCompletionHandler: ^(NSError *err) {
	  if (err)
	    {
	      /* The framework has not taken the image.  */
	      if (copy)
		[[NSFileManager defaultManager] removeItemAtURL: copy
							  error: NULL];
	      if ([[err domain] isEqualToString: UNErrorDomain]
		  && [err code] == UNErrorCodeNotificationsNotAllowed)
		ns_notification_message ("Notifications of Emacs are not"
					 " allowed, see System Settings >"
					 " Notifications", nil);
	      else
		ns_notification_message ("Notification failed: %s",
					 [err localizedDescription]);
	    }
	  else if (!registered)
	    ns_notification_message ("Notification without its buttons", nil);
	  dispatch_group_leave (ns_notification_group);
	}];
    });
  return lisp_id;
}

DEFUN ("ns-notifications-close", Fns_notifications_close,
       Sns_notifications_close, 1, 1, 0,
       doc: /* Remove the notification with ID.
ID is a value of `ns-notifications-notify'.  None of the functions that
were specified for the notification is called.  */)
  (Lisp_Object id)
{
  CHECK_FIXNAT (id);
  if (ns_notification_queue)
    {
      NSString *key = [NSString stringWithFormat: @"%lld",
				(long long) XFIXNAT (id)];
      ns_notifications = Fdelq (assq_no_quit (id, ns_notifications),
				ns_notifications);
      dispatch_group_async (ns_notification_group, ns_notification_queue, ^{
	  ns_remove_notification
	    ([UNUserNotificationCenter currentNotificationCenter], key);
	});
    }
  return Qnil;
}

void
syms_of_nsnotify (void)
{
  DEFSYM (QCtitle, ":title");
  DEFSYM (QCbody, ":body");
  DEFSYM (QCreplaces_id, ":replaces-id");
  DEFSYM (QCurgency, ":urgency");
  DEFSYM (QCsound, ":sound");
  DEFSYM (QCimage_path, ":image-path");
  DEFSYM (QCactions, ":actions");
  DEFSYM (QCreply, ":reply");
  DEFSYM (QCon_action, ":on-action");
  DEFSYM (QCon_reply, ":on-reply");
  DEFSYM (QCon_close, ":on-close");
  DEFSYM (Qlow, "low");
  DEFSYM (Qdismissed, "dismissed");
  DEFSYM (Qmessage, "message");
  DEFSYM (Qns_notifications__call, "ns-notifications--call");

  staticpro (&ns_notifications);
  ns_notifications = Qnil;

  defsubr (&Sns_notifications_notify);
  defsubr (&Sns_notifications_close);
}
