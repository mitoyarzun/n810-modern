"""Make NetSurf's framebuffer frontend accept the N810's Enter key.

Run from the root of netsurf-all; see tools/build-netsurf.sh.

On the N810, Enter arrives through SDL as keypad Enter (SDLK_KP_ENTER, which
libnsfb maps to NSFB_KEY_KP_ENTER, 271). The location bar accepts only
NSFB_KEY_RETURN, so Enter did nothing. Worse, fbtk_keycode_to_ucs4() knows
only codes up to 127 and returns -1 for the rest, and the text widget inserts
that -1 as a character. The location bar then shows a box for Enter, and for
every other key that has no character (the zoom and full-screen keys).

Numbers and symbols on the N810 come from the Fn key. X11 applies Fn, Shift
and the keyboard layout, and SDL reports the result in keysym.unicode, but
libnsfb reads only keysym.sym (the bare key, "q" for Fn+Q) and applies its
own US table. So Fn did nothing.

Changes:

  1. fbtk/event.c: treat keypad Enter as Return, so web page forms get it too.
  2. fbtk/text.c: the location bar submits on keypad Enter.
  3. fbtk/text.c: do not insert a key that has no character, and in the
     location bar (which stores bytes) accept ASCII only.
  4. libnsfb SDL surface: turn on SDL's character translation, and for a key
     that produces a printable character, pass that character on, marked with
     UCS4_FLAG. Keys with no character and Ctrl shortcuts are unchanged.
  5. fbtk/event.c: return a marked character as it is, with no second Shift.
  6. libnsfb SDL surface: the N810's full-screen key (F6) toggles full screen.
"""

UCS4_FLAG = '0x40000000'  # must match in libnsfb and NetSurf
import sys

def patch(path, old, new, label):
    s = open(path, encoding='latin-1').read()
    if new in s:
        print('    %s: already patched' % label)
        return
    if old not in s:
        sys.exit('%s: pattern not found -- NetSurf changed, check by hand' % label)
    open(path, 'w', encoding='latin-1').write(s.replace(old, new, 1))
    print('    %s' % label)

patch('netsurf/frontends/framebuffer/fbtk/event.c',
      '''	int ucs4 = -1;

	if (mods & FBTK_MOD_LSHIFT || mods & FBTK_MOD_RSHIFT) {''',
      '''	int ucs4 = -1;

	/* The N810 sends Enter as keypad Enter. */
	if (code == NSFB_KEY_KP_ENTER)
		code = NSFB_KEY_RETURN;

	if (mods & FBTK_MOD_LSHIFT || mods & FBTK_MOD_RSHIFT) {''',
      'event.c: keypad Enter is Return')

patch('netsurf/frontends/framebuffer/fbtk/text.c',
      '''	case NSFB_KEY_RETURN:
		widget->u.text.enter(widget->u.text.pw, widget->u.text.text);''',
      '''	case NSFB_KEY_RETURN:
	case NSFB_KEY_KP_ENTER:
		widget->u.text.enter(widget->u.text.pw, widget->u.text.text);''',
      'text.c: the location bar submits on keypad Enter')

patch('netsurf/frontends/framebuffer/fbtk/text.c',
      '''		/* allow for new character and null */
		temp = realloc(widget->u.text.text, widget->u.text.len + 2);''',
      '''		/* A key with no character (zoom, full screen) is not text,
		 * and this field stores bytes: ASCII only. */
		if (fbtk_keycode_to_ucs4(value, modifier) < 0 ||
		    fbtk_keycode_to_ucs4(value, modifier) > 0x7f)
			break;

		/* allow for new character and null */
		temp = realloc(widget->u.text.text, widget->u.text.len + 2);''',
      'text.c: keys with no character are not inserted')


patch('libnsfb/src/surface/sdl.c',
      '''    if (sdl_screen == NULL ) {
        fprintf(stderr, "Unable to set video: %s\\n", SDL_GetError());
        return -1;
    }
''',
      '''    if (sdl_screen == NULL ) {
        fprintf(stderr, "Unable to set video: %s\\n", SDL_GetError());
        return -1;
    }

    /* N810: ask SDL for the character X11 made of each key press. */
    SDL_EnableUNICODE(1);
''',
      'sdl.c: SDL character translation on')

patch('libnsfb/src/surface/sdl.c',
      '''    case SDL_KEYDOWN:
	event->type = NSFB_EVENT_KEY_DOWN;
	event->value.keycode = sdl_nsfb_map[sdlevent.key.keysym.sym];
	break;''',
      '''    case SDL_KEYDOWN:
	event->type = NSFB_EVENT_KEY_DOWN;
	event->value.keycode = sdl_nsfb_map[sdlevent.key.keysym.sym];
	/* N810: Fn, Shift and the layout are in keysym.unicode. Pass a
	 * printable character on as it is, marked so that NetSurf does not
	 * apply Shift again. */
	if (sdlevent.key.keysym.unicode >= 0x20 &&
	    sdlevent.key.keysym.unicode != 0x7f &&
	    !(sdlevent.key.keysym.mod & KMOD_CTRL))
		event->value.keycode = (enum nsfb_key_code_e)
			(%s | sdlevent.key.keysym.unicode);
	break;''' % UCS4_FLAG,
      'sdl.c: printable keys carry their character')

patch('netsurf/frontends/framebuffer/fbtk/event.c',
      '''	/* The N810 sends Enter as keypad Enter. */''',
      '''	/* A character that libnsfb took from SDL: use it as it is. */
	if (code & %s)
		return code & ~%s;

	/* The N810 sends Enter as keypad Enter. */''' % (UCS4_FLAG, UCS4_FLAG),
      'event.c: marked characters pass through')

patch('libnsfb/src/surface/sdl.c',
      '''    case SDL_KEYDOWN:
	event->type = NSFB_EVENT_KEY_DOWN;''',
      '''    case SDL_KEYDOWN:
	/* N810: the full-screen key sends F6. */
	if (sdlevent.key.keysym.sym == SDLK_F6) {
		SDL_WM_ToggleFullScreen(nsfb->surface_priv);
		break;
	}
	event->type = NSFB_EVENT_KEY_DOWN;''',
      'sdl.c: the full-screen key toggles full screen')
