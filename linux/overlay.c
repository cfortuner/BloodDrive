// BloodDrive X11 display adapter. The window never takes focus, intercepts
// pointer events, captures pixels or moves the desktop's real pointer.
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/extensions/Xrender.h>
#include <X11/extensions/shape.h>
#include <X11/keysym.h>
#include <cairo/cairo-xlib.h>
#include <errno.h>
#include <math.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static struct {
    Display *display;
    Window window;
    Colormap colormap;
    Pixmap mask;
    cairo_surface_t *surface, *frame, *shape;
    Atom close_atom;
    int width, height, visible, suspended;
} overlay;

static double limit(double value, double lo, double hi) {
    return fmax(lo, fmin(hi, value));
}

static void tint(cairo_t *cr, uint64_t rgba, double opacity) {
    cairo_set_source_rgba(cr, ((rgba >> 24) & 255) / 255.0, ((rgba >> 16) & 255) / 255.0,
                          ((rgba >> 8) & 255) / 255.0, (rgba & 255) / 255.0 * opacity);
}

static void outline(cairo_t *cr, uint64_t color) {
    tint(cr, 0xffe8ecff, 0.68);
    cairo_set_line_width(cr, 3.5);
    cairo_stroke_preserve(cr);
    tint(cr, color, 1);
    cairo_set_line_width(cr, 2.4);
    cairo_stroke(cr);
}

static void rounded(cairo_t *cr, double x, double y, double w, double h, double r) {
    r = fmin(r, fmin(w,h)/2);
    const double q = 1.5707963267948966;
    cairo_new_sub_path(cr);
    cairo_arc(cr, x+w-r, y+r, r, -q, 0);
    cairo_arc(cr, x+w-r, y+h-r, r, 0, q);
    cairo_arc(cr, x+r, y+h-r, r, q, 2*q);
    cairo_arc(cr, x+r, y+r, r, 2*q, 3*q);
    cairo_close_path(cr);
}

static void arrow(cairo_t *cr, double ax, double ay, double x, double y, uint64_t color) {
    double theta = atan2(y-ay, x-ax);
    cairo_move_to(cr,ax,ay);
    cairo_curve_to(cr, ax+(x-ax)*0.6,ay+(y-ay)*0.25, x-(x-ax)*0.18,y-(y-ay)*0.18,x,y);
    for (int sign = -1; sign <= 1; sign += 2) {
        cairo_move_to(cr,x,y);
        cairo_line_to(cr,x-15*cos(theta+sign*0.57), y-15*sin(theta+sign*0.57));
    }
    outline(cr,color);
}

// Input is validated UTF-8 from Blood. Copy only for this call and wrap at
// character boundaries so no borrowed pointer survives the FFI boundary.
static void caption(cairo_t *cr, int label, double x, double y, double w, double h,
                    uint64_t color, const uint8_t *text, uint64_t length) {
    if (!text || !length || length > 4096 || w < 50 || h < 50) return;
    char buffer[4097];
    memcpy(buffer,text,(size_t)length);
    buffer[length] = 0;
    cairo_select_font_face(cr,"Sans",CAIRO_FONT_SLANT_NORMAL,CAIRO_FONT_WEIGHT_NORMAL);
    cairo_set_font_size(cr,18);
    double available = fmin(390,w-44), longest = 0;
    int starts[32], ends[32], count = 0;
    for (int i=0; i<(int)length && count<32 && (count+1)*25+24<h;) {
        while (i<(int)length && buffer[i]==' ') ++i;
        if (i==(int)length) break;
        int start=i, space=-1;
        while (i<(int)length) {
            int j=i+1;
            while (j<(int)length && ((unsigned char)buffer[j] & 0xc0)==0x80) ++j;
            if (buffer[i]==' ') space=i;
            char saved=buffer[j]; buffer[j]=0;
            cairo_text_extents_t e;
            cairo_text_extents(cr,buffer+start,&e);
            buffer[j]=saved;
            if (e.x_advance>available && i>start) {
                if (space>start) i=space;
                break;
            }
            i=j;
        }
        starts[count]=start; ends[count++]=i;
        char saved=buffer[i]; buffer[i]=0;
        cairo_text_extents_t e;
        cairo_text_extents(cr,buffer+start,&e);
        longest=fmax(longest,e.x_advance);
        buffer[i]=saved;
    }
    if (!count) return;
    double bw=longest+28, bh=25*count+16;
    double left=limit((label?x:w/2)-bw/2,8,w-bw-8);
    double top=label?(y>bh+75?y-bh-62:y+62):(h-bh)/2;
    top=limit(top,8,h-bh-8);
    if (label) arrow(cr,left+bw/2,top>y?top:top+bh,x,y,color);
    rounded(cr,left,top,bw,bh,20);
    tint(cr,0x241518ff,1); cairo_fill(cr);
    tint(cr,0xffffffff,1);
    for (int i=0; i<count; ++i) {
        char saved=buffer[ends[i]];
        buffer[ends[i]]=0;
        cairo_move_to(cr,left+14,top+27+i*25);
        cairo_show_text(cr,buffer+starts[i]);
        buffer[ends[i]]=saved;
    }
}

static void render_guide(cairo_t *cr, int kind, double x, double y, double w, double h,
                         uint64_t rgba, const uint8_t *text, uint64_t length) {
    double sw=overlay.width, sh=overlay.height;
    x=limit(x,0,1)*sw; y=limit(y,0,1)*sh;
    double width=w>0?limit(w*sw,1,sw):(kind==3?116:kind==4?176:188);
    double height=h>0?limit(h*sh,1,sh):(kind==3?58:kind==4?29:94);
    uint64_t color=rgba?rgba:(kind==4?0xff657aff:0xeb2846ff);
    cairo_set_line_join(cr,CAIRO_LINE_JOIN_ROUND);
    cairo_set_line_cap(cr,CAIRO_LINE_CAP_ROUND);
    switch (kind) {
        case 1:
            cairo_translate(cr,x,y);
            cairo_scale(cr,x+19>sw?-1:1,y+20>sh?-1:1);
            cairo_move_to(cr,0,0); cairo_line_to(cr,17,6); cairo_line_to(cr,10,10);
            cairo_line_to(cr,6,18); cairo_close_path(cr);
            tint(cr,color,1); cairo_fill_preserve(cr);
            tint(cr,0xffffffff,1); cairo_set_line_width(cr,1.5); cairo_stroke(cr);
            break;
        case 2:
            arrow(cr,limit(x+(x<sw/2?146:-146),4,sw-4),
                     limit(y+(y<sh/2?140:-140),4,sh-4),x,y,color);
            break;
        case 3:
            cairo_save(cr); cairo_translate(cr,x,y); cairo_scale(cr,width/2,height/2);
            cairo_arc(cr,0,0,1,0,6.283185307179586); cairo_restore(cr);
            outline(cr,color);
            break;
        case 4:
            if (overlay.shape) {
                // A binary mask cannot express a translucent wash. Underline
                // the target instead so its contents remain readable.
                tint(cr,color,1);
                cairo_rectangle(cr,x-width/2,y+height/2-3,width,3);
            } else {
                tint(cr,color,0.39);
                cairo_rectangle(cr,x-width/2,y-height/2,width,height);
            }
            cairo_fill(cr);
            break;
        case 5:
            rounded(cr,x-width/2,y-height/2,width,height,7);
            outline(cr,color);
            break;
        case 6: case 17:
            caption(cr,kind==17,x,y,sw,sh,color,text,length);
            break;
    }
}

void bd_linux_close(void) {
    if (overlay.shape) cairo_surface_destroy(overlay.shape);
    if (overlay.surface) cairo_surface_destroy(overlay.surface);
    if (overlay.frame) cairo_surface_destroy(overlay.frame);
    if (overlay.mask) XFreePixmap(overlay.display,overlay.mask);
    if (overlay.window) XDestroyWindow(overlay.display,overlay.window);
    if (overlay.colormap) XFreeColormap(overlay.display,overlay.colormap);
    if (overlay.display) XCloseDisplay(overlay.display);
    memset(&overlay,0,sizeof overlay);
}

int32_t bd_linux_open(void) {
    if (overlay.display) return 1;
    Display *d=overlay.display=XOpenDisplay(NULL);
    if (!d) return 0;
    int major=0,minor=0;
    if (!XShapeQueryVersion(d,&major,&minor) || (major==1 && minor<1)) goto fail;
    int s=DefaultScreen(d);
    Window root=RootWindow(d,s);
    overlay.width=DisplayWidth(d,s);
    overlay.height=DisplayHeight(d,s);
    Visual *visual=DefaultVisual(d,s);
    int depth=DefaultDepth(d,s);
    XVisualInfo info;
    int argb=0;
    if (XMatchVisualInfo(d,s,32,TrueColor,&info)) {
        XRenderPictFormat *fmt=XRenderFindVisualFormat(d,info.visual);
        if (fmt && fmt->type==PictTypeDirect && fmt->direct.alphaMask) {
            argb=1; visual=info.visual; depth=32;
        }
    }
    overlay.colormap=XCreateColormap(d,root,visual,AllocNone);
    XSetWindowAttributes attr={0};
    attr.colormap=overlay.colormap;
    attr.override_redirect=True;
    attr.event_mask=ExposureMask|StructureNotifyMask|KeyPressMask;
    overlay.window=XCreateWindow(d,root,0,0,overlay.width,overlay.height,0,depth,InputOutput,visual,
        CWColormap|CWBorderPixel|CWBackPixel|CWOverrideRedirect|CWEventMask,&attr);
    XStoreName(d,overlay.window,"BloodDrive");
    XShapeCombineRectangles(d,overlay.window,ShapeInput,0,0,NULL,0,ShapeSet,Unsorted);
    overlay.close_atom=XInternAtom(d,"WM_DELETE_WINDOW",False);
    XSetWMProtocols(d,overlay.window,&overlay.close_atom,1);
    overlay.surface=cairo_xlib_surface_create(d,overlay.window,visual,overlay.width,overlay.height);
    overlay.frame=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,overlay.width,overlay.height);
    if (cairo_surface_status(overlay.surface) || cairo_surface_status(overlay.frame)) goto fail;
    char name[64]; snprintf(name,sizeof name,"_NET_WM_CM_S%d",s);
    if (!argb || XGetSelectionOwner(d,XInternAtom(d,name,False))==None) {
        // Non-composited X11 needs a binary bounding shape to keep the rest
        // of the desktop visible. ShapeInput remains empty independently.
        overlay.mask=XCreatePixmap(d,root,overlay.width,overlay.height,1);
        overlay.shape=cairo_xlib_surface_create_for_bitmap(d,overlay.mask,ScreenOfDisplay(d,s),overlay.width,overlay.height);
        if (cairo_surface_status(overlay.shape)) goto fail;
    }
    XFlush(d);
    return 1;
fail:
    bd_linux_close();
    return 0;
}

double bd_linux_width(void) { return overlay.width; }
double bd_linux_height(void) { return overlay.height; }

static void present(cairo_surface_t *dest) {
    cairo_t *cr=cairo_create(dest);
    cairo_set_operator(cr,CAIRO_OPERATOR_SOURCE);
    cairo_set_source_surface(cr,overlay.frame,0,0);
    cairo_paint(cr);
    cairo_destroy(cr);
    cairo_surface_flush(dest);
}

// The screen consent dialog lives on another connection. Synchronize the
// unmap before it is shown and never remap until that request has ended.
Display *bd_linux_display(void) { return overlay.window ? overlay.display : NULL; }

int bd_linux_suspended(void) {
    XWindowAttributes a;
    return bd_linux_display() && overlay.suspended &&
        XGetWindowAttributes(overlay.display,overlay.window,&a) && a.map_state==IsUnmapped;
}

void bd_linux_suspend(int suspended) {
    if (!bd_linux_display() || overlay.suspended==suspended) return;
    overlay.suspended=suspended;
    if (suspended) {
        XUnmapWindow(overlay.display,overlay.window);
    } else if (overlay.visible) {
        XMapRaised(overlay.display,overlay.window);
        present(overlay.surface);
    }
    XSync(overlay.display,False);
}

void bd_linux_draw(int32_t kind, double x, double y, double w, double h,
                   uint64_t rgba, const uint8_t *text, uint64_t length) {
    if (!overlay.display || !overlay.window) return;
    if ((kind<1 || kind>6) && kind!=17) {
        XUnmapWindow(overlay.display,overlay.window);
        overlay.visible=0;
    } else {
        cairo_t *cr=cairo_create(overlay.frame);
        cairo_set_operator(cr,CAIRO_OPERATOR_CLEAR); cairo_paint(cr);
        cairo_set_operator(cr,CAIRO_OPERATOR_OVER);
        render_guide(cr,kind,x,y,w,h,rgba,text,length);
        cairo_destroy(cr);
        if (overlay.shape) {
            present(overlay.shape);
            XShapeCombineMask(overlay.display,overlay.window,ShapeBounding,0,0,overlay.mask,ShapeSet);
        }
        overlay.visible=1;
        if (!overlay.suspended) {
            XMapRaised(overlay.display,overlay.window);
            present(overlay.surface);
        }
    }
    XFlush(overlay.display);
}

int32_t bd_linux_poll(int32_t timeout_ms) {
    Display *d=overlay.display;
    if (!d || !overlay.window) return -1;
    if (!XPending(d)) {
        struct pollfd fd={ConnectionNumber(d),POLLIN,0};
        int n=poll(&fd,1,timeout_ms);
        if (n<0) return errno==EINTR?0:-1;
        if (fd.revents & (POLLERR|POLLHUP|POLLNVAL)) return -1;
    }
    int repaint=0;
    while (XPending(d)) {
        XEvent ev; XNextEvent(d,&ev);
        if (ev.type==DestroyNotify) { overlay.window=None; return -1; }
        if (ev.type==ClientMessage && (Atom)ev.xclient.data.l[0]==overlay.close_atom) return -1;
        if (ev.type==KeyPress && XLookupKeysym(&ev.xkey,0)==XK_Escape) return -1;
        if (ev.type==Expose) repaint=1;
    }
    if (repaint && overlay.visible && !overlay.suspended) { present(overlay.surface); XFlush(d); }
    return 0;
}
