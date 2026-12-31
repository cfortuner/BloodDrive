// One X11 screenshot for one explicitly approved MCP request. Only the
// selected X screen is read. An extended desktop may span several monitors.
// X11 clients share a trust boundary. Device checks reject ordinary XTEST
// and XSendEvent input but cannot authenticate a user on a hostile server.
#ifndef _POSIX_C_SOURCE
#define _POSIX_C_SOURCE 200809L
#endif
#include <X11/Xlib.h>
#include <X11/Xutil.h>
#include <X11/Xatom.h>
#include <X11/keysym.h>
#include <X11/extensions/XInput2.h>
#include <cairo/cairo-xlib.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <jpeglib.h>

Display *bd_linux_display(void);
void bd_linux_suspend(int suspended);
int bd_linux_suspended(void);
double bd_linux_width(void);
double bd_linux_height(void);

enum {
    PROMPT_W = 528, PROMPT_H = 260,
    SHARE_X = 336, SHARE_Y = 194, SHARE_W = 164, SHARE_H = 42,
    TIMEOUT_MS = 15000, ARM_MS = 650, SETTLE_MS = 250,
    MAX_EDGE = 1920, MAX_JPEG = 4*1024*1024
};

static struct {
    Display *display;
    Window window;
    cairo_surface_t *surface;
    int xi, width, height, pressing, visible, painted;
    int64_t armed, deadline, settle;
    unsigned char *jpeg;
    unsigned long size;
} request;

static int64_t milliseconds(void) {
    struct timespec now;
    if (clock_gettime(CLOCK_MONOTONIC,&now)) return -1;
    return (int64_t)now.tv_sec*1000 + now.tv_nsec/1000000;
}

static void wipe_bytes(void *bytes, size_t n) {
    volatile unsigned char *p=bytes;
    while (n--) *p++=0;
}

// The foreground event loop performs all X11 calls. Before dispatching
// input, finish any pending X11 errors rather than letting the default
// handler log messages or terminate the MCP process on a stale drawable.
static int request_error;
static int x11_error(Display *d, XErrorEvent *e) {
    (void)d; (void)e;
    request_error=1;
    return 0;
}

static int screen_available(Display *d) {
    if (!d) return 0;
    const char *name=DisplayString(d), *session=getenv("XDG_SESSION_TYPE");
    const char *wayland=getenv("WAYLAND_DISPLAY");
    if ((wayland && *wayland) || (session && !strcmp(session,"wayland"))) return 0;
    if (!name || (name[0]!=':' && strncmp(name,"unix:",5)!=0)) return 0;
    int opcode,event,error;
    if (XQueryExtension(d,"XWAYLAND",&opcode,&event,&error)) return 0;
    XWindowAttributes a;
    if (!XGetWindowAttributes(d,DefaultRootWindow(d),&a)) return 0;
    return a.visual->class==TrueColor && a.width>=PROMPT_W && a.height>=PROMPT_H &&
        a.width==bd_linux_width() && a.height==bd_linux_height() &&
        (int64_t)a.width*a.height<=24*1024*1024;
}

static int input_version(Display *d, int *opcode) {
    int first_event,first_error,major=2,minor=0;
    return XQueryExtension(d,"XInputExtension",opcode,&first_event,&first_error) &&
        XIQueryVersion(d,&major,&minor)==Success && major>=2;
}

int32_t bd_linux_capture_supported(void) {
    Display *d=bd_linux_display();
    int opcode;
    return screen_available(d) && input_version(d,&opcode);
}

// Selection on a master pointer delivers the actual originating device in
// sourceid. Only attached evdev/libinput slave pointers can grant consent.
// No device is opened or read. Missing provenance fails closed.
static int direct_pointer(Display *d, int source) {
    if (source<2) return 0;
    int count=0, trusted=0;
    XIDeviceInfo *info=XIQueryDevice(d,source,&count);
    if (!info) return 0;
    if (count==1 && info->enabled && info->use==XISlavePointer && info->name &&
        !strstr(info->name,"XTEST")) {
        Atom prop=XInternAtom(d,"Device Node",True);
        unsigned char *raw=NULL;
        Atom type=None;
        int format=0;
        unsigned long len=0,after=0;
        if (prop!=None && XIGetProperty(d,source,prop,0,16,False,XA_STRING,
                &type,&format,&len,&after,&raw)==Success &&
                type==XA_STRING && format==8 && raw && !after) {
            static const char prefix[]="/dev/input/event";
            if (len && !raw[len-1]) --len;
            if (len>=sizeof prefix && len<64 && !memcmp(raw,prefix,sizeof prefix-1)) {
                size_t i=sizeof prefix-1;
                while (i<len && raw[i]>='0' && raw[i]<='9') ++i;
                if (i==len) {
                    char node[64]; struct stat st;
                    memcpy(node,raw,len); node[len]=0;
                    trusted=!lstat(node,&st) && S_ISCHR(st.st_mode);
                }
            }
        }
        if (raw) XFree(raw);
    }
    XIFreeDeviceInfo(info);
    return trusted;
}

static void prompt_text(cairo_t *cr, double x, double y, double size, int bold, const char *s) {
    cairo_select_font_face(cr,"Sans",CAIRO_FONT_SLANT_NORMAL,
                           bold?CAIRO_FONT_WEIGHT_BOLD:CAIRO_FONT_WEIGHT_NORMAL);
    cairo_set_font_size(cr,size);
    cairo_move_to(cr,x,y);
    cairo_show_text(cr,s);
}

static int paint_prompt(void) {
    cairo_t *cr=cairo_create(request.surface);
    cairo_set_source_rgb(cr,0.14,0.09,0.105); cairo_paint(cr);
    cairo_set_source_rgb(cr,1.0,0.52,0.59);
    prompt_text(cr,26,32,13,1,"BLOODDRIVE   /   SCREEN ACCESS");
    cairo_set_source_rgb(cr,1,1,1);
    prompt_text(cr,26,67,23,1,"Share one screenshot?");
    char scope[112];
    snprintf(scope,sizeof scope,"Whole X11 screen %d (%d × %d), including all its monitors.",
             DefaultScreen(request.display),request.width,request.height);
    prompt_text(cr,26,98,14,0,scope);
    prompt_text(cr,26,121,14,0,"Private windows and notifications may be visible.");
    prompt_text(cr,26,144,14,0,"The connected MCP client may store or forward the image.");
    cairo_set_source_rgb(cr,0.96,0.76,0.81);
    prompt_text(cr,26,169,13,0,"Esc cancels. This request expires after 15 seconds.");
    cairo_set_source_rgb(cr,0.29,0.23,0.25);
    cairo_rectangle(cr,210,SHARE_Y,114,SHARE_H); cairo_fill(cr);
    cairo_set_source_rgb(cr,0.75,0.065,0.20);
    cairo_rectangle(cr,SHARE_X,SHARE_Y,SHARE_W,SHARE_H); cairo_fill(cr);
    cairo_set_source_rgb(cr,1,1,1);
    prompt_text(cr,246,221,14,1,"Deny");
    prompt_text(cr,372,221,14,1,"Share once");
    int ok=cairo_status(cr)==CAIRO_STATUS_SUCCESS;
    cairo_destroy(cr);
    cairo_surface_flush(request.surface);
    XFlush(request.display);
    return ok && cairo_surface_status(request.surface)==CAIRO_STATUS_SUCCESS;
}

static void dismiss_prompt(void) {
    if (request.surface) cairo_surface_destroy(request.surface);
    request.surface=NULL;
    if (request.window) XDestroyWindow(request.display,request.window);
    request.window=None;
    if (request.display) XSync(request.display,False);
}

static void end_dialog(void) {
    XErrorHandler prior=XSetErrorHandler(x11_error);
    dismiss_prompt();
    if (request.display) XCloseDisplay(request.display);
    request.display=NULL;
    bd_linux_suspend(0);
    XSetErrorHandler(prior);
}

void bd_linux_capture_cancel(void) {
    end_dialog();
    if (request.jpeg) {
        wipe_bytes(request.jpeg,request.size);
        free(request.jpeg);
    }
    memset(&request,0,sizeof request);
}

int32_t bd_linux_capture_begin(void) {
    if (request.display || request.jpeg || !bd_linux_capture_supported()) return 0;
    request_error=0;
    XErrorHandler prior=XSetErrorHandler(x11_error);
    Display *d=request.display=XOpenDisplay(DisplayString(bd_linux_display()));
    if (!d || !screen_available(d) || !input_version(d,&request.xi)) goto fail;
    int s=DefaultScreen(d);
    request.width=DisplayWidth(d,s);
    request.height=DisplayHeight(d,s);
    bd_linux_suspend(1);
    if (!bd_linux_suspended()) goto fail;
    request.window=XCreateSimpleWindow(d,RootWindow(d,s),
        (request.width-PROMPT_W)/2,(request.height-PROMPT_H)/2,
        PROMPT_W,PROMPT_H,0,BlackPixel(d,s),BlackPixel(d,s));
    XStoreName(d,request.window,"BloodDrive - Screen access");
    XSizeHints hints={0};
    hints.flags=PMinSize|PMaxSize;
    hints.min_width=hints.max_width=PROMPT_W;
    hints.min_height=hints.max_height=PROMPT_H;
    XSetWMNormalHints(d,request.window,&hints);
    Atom close=XInternAtom(d,"WM_DELETE_WINDOW",False);
    XSetWMProtocols(d,request.window,&close,1);
    XSelectInput(d,request.window,ExposureMask|KeyPressMask|StructureNotifyMask|
                 VisibilityChangeMask|ButtonPressMask|ButtonReleaseMask);
    unsigned char bits[XIMaskLen(XI_ButtonRelease)]={0};
    XISetMask(bits,XI_ButtonPress);
    XISetMask(bits,XI_ButtonRelease);
    XIEventMask mask={XIAllMasterDevices,sizeof bits,bits};
    if (XISelectEvents(d,request.window,&mask,1)!=Success) goto fail;
    request.surface=cairo_xlib_surface_create(d,request.window,DefaultVisual(d,s),PROMPT_W,PROMPT_H);
    if (cairo_surface_status(request.surface)!=CAIRO_STATUS_SUCCESS) goto fail;
    request.deadline=milliseconds()+TIMEOUT_MS;
    XMapRaised(d,request.window);
    XSync(d,False);
    if (request_error) goto fail;
    XSetErrorHandler(prior);
    return 1;
fail:
    bd_linux_capture_cancel();
    XSetErrorHandler(prior);
    return 0;
}

// Libjpeg's default error handler exits the process. Keep compression failures
// local to this request and do not print image diagnostics to either stream.
struct Encoder {
    struct jpeg_compress_struct c;
    struct jpeg_error_mgr error;
    struct jpeg_destination_mgr sink;
    jmp_buf escape;
    uint8_t row[MAX_EDGE*3];
    unsigned char *bytes;
    unsigned long length;
};

static void encoding_error(j_common_ptr c) {
    struct Encoder *enc=(struct Encoder *)c;
    longjmp(enc->escape,1);
}

static void silence_jpeg(j_common_ptr c) { (void)c; }

// Keep a single bounded allocation. This also lets us wipe partial output
// even when the compressor fails before calling term_destination.
static void jpeg_buffer_init(j_compress_ptr c) {
    struct Encoder *enc=(struct Encoder *)c;
    enc->sink.next_output_byte=enc->bytes;
    enc->sink.free_in_buffer=MAX_JPEG;
}

static boolean jpeg_buffer_full(j_compress_ptr c) {
    struct Encoder *enc=(struct Encoder *)c;
    longjmp(enc->escape,1);
}

static void jpeg_buffer_done(j_compress_ptr c) {
    struct Encoder *enc=(struct Encoder *)c;
    enc->length=MAX_JPEG-enc->sink.free_in_buffer;
}

static unsigned char channel_value(unsigned long pixel, unsigned long mask) {
    if (!mask) return 0;
    pixel &= mask;
    while (!(mask & 1)) { mask>>=1; pixel>>=1; }
    return (unsigned char)((pixel*255u+mask/2)/mask);
}

static int encode_image(XImage *image, unsigned char **out, unsigned long *length) {
    if (image->width<1 || image->height<1 || !image->red_mask || !image->green_mask || !image->blue_mask) return 0;
    struct Encoder *enc=calloc(1,sizeof *enc);
    if (!enc) return 0;
    enc->bytes=malloc(MAX_JPEG);
    if (!enc->bytes) { free(enc); return 0; }
    enc->c.err=jpeg_std_error(&enc->error);
    enc->error.error_exit=encoding_error;
    enc->error.output_message=silence_jpeg;
    if (setjmp(enc->escape)) {
        jpeg_destroy_compress(&enc->c);
        wipe_bytes(enc->bytes,MAX_JPEG);
        free(enc->bytes);
        wipe_bytes(enc,sizeof *enc); free(enc);
        return 0;
    }
    int width=image->width, height=image->height;
    int edge=width>height?width:height;
    if (edge>MAX_EDGE) {
        width=width*MAX_EDGE/edge; height=height*MAX_EDGE/edge;
        if (!width) width=1;
        if (!height) height=1;
    }
    jpeg_create_compress(&enc->c);
    enc->sink.init_destination=jpeg_buffer_init;
    enc->sink.empty_output_buffer=jpeg_buffer_full;
    enc->sink.term_destination=jpeg_buffer_done;
    enc->c.dest=&enc->sink;
    enc->c.image_width=width;
    enc->c.image_height=height;
    enc->c.input_components=3;
    enc->c.in_color_space=JCS_RGB;
    jpeg_set_defaults(&enc->c);
    jpeg_set_quality(&enc->c,85,TRUE);
    jpeg_start_compress(&enc->c,TRUE);
    while (enc->c.next_scanline<enc->c.image_height) {
        int sy=(int)((uint64_t)enc->c.next_scanline*image->height/height);
        for (int x=0; x<width; ++x) {
            unsigned long pixel=XGetPixel(image,(int)((uint64_t)x*image->width/width),sy);
            enc->row[x*3]=channel_value(pixel,image->red_mask);
            enc->row[x*3+1]=channel_value(pixel,image->green_mask);
            enc->row[x*3+2]=channel_value(pixel,image->blue_mask);
        }
        JSAMPROW row=enc->row;
        jpeg_write_scanlines(&enc->c,&row,1);
    }
    jpeg_finish_compress(&enc->c);
    jpeg_destroy_compress(&enc->c);
    int ok=enc->length>0 && enc->length<=MAX_JPEG;
    if (ok) { *out=enc->bytes; *length=enc->length; }
    else { wipe_bytes(enc->bytes,MAX_JPEG); free(enc->bytes); }
    wipe_bytes(enc,sizeof *enc);
    free(enc);
    return ok;
}

// A full primary press/release on the same visible button and physical
// device is the sole way to approve. Older or synthetic events only cancel.
static int accept_button(const XIDeviceEvent *ev, int64_t now) {
    if (ev->send_event || ev->event!=request.window || ev->child!=None ||
        ev->detail!=Button1 || (ev->flags & XIPointerEmulated) ||
        !request.visible || !request.painted || now<request.armed ||
        ev->event_x<SHARE_X || ev->event_x>=SHARE_X+SHARE_W ||
        ev->event_y<SHARE_Y || ev->event_y>=SHARE_Y+SHARE_H ||
        !direct_pointer(request.display,ev->sourceid)) return -1;
    Window root=DefaultRootWindow(request.display),child;
    int left,top;
    if (ev->root!=root || !XTranslateCoordinates(request.display,request.window,root,
            0,0,&left,&top,&child) || left<0 || top<0 ||
        left+PROMPT_W>request.width || top+PROMPT_H>request.height ||
        ev->root_x!=left+ev->event_x || ev->root_y!=top+ev->event_y) return -1;
    if (ev->evtype==XI_ButtonPress) {
        request.pressing=ev->sourceid;
        return 0;
    }
    if (ev->evtype!=XI_ButtonRelease || ev->sourceid!=request.pressing) return -1;
    int rx,ry,x,y;
    unsigned int state;
    if (!XQueryPointer(request.display,request.window,&root,&child,&rx,&ry,&x,&y,&state) ||
        child!=None || x<SHARE_X || x>=SHARE_X+SHARE_W || y<SHARE_Y || y>=SHARE_Y+SHARE_H) return -1;
    return 1;
}

static int prompt_event(XEvent *ev, int64_t now) {
    Display *d=request.display;
    if (ev->type==GenericEvent && ev->xcookie.extension==request.xi) {
        if (ev->xcookie.send_event || !XGetEventData(d,&ev->xcookie)) return -1;
        int status=-1;
        if (ev->xcookie.evtype==XI_ButtonPress || ev->xcookie.evtype==XI_ButtonRelease)
            status=accept_button((XIDeviceEvent *)ev->xcookie.data,now);
        XFreeEventData(d,&ev->xcookie);
        return status;
    }
    switch (ev->type) {
        case Expose:
            if (!paint_prompt()) return -2;
            if (!request.painted) request.armed=now+ARM_MS;
            request.painted=1;
            break;
        case VisibilityNotify:
            if (ev->xvisibility.send_event) return -1;
            request.visible=ev->xvisibility.state==VisibilityUnobscured;
            if (!request.visible) request.pressing=0;
            break;
        case ConfigureNotify:
            if (ev->xconfigure.width!=PROMPT_W || ev->xconfigure.height!=PROMPT_H) return -1;
            request.pressing=0;
            break;
        case ButtonPress: case ButtonRelease:
            // Core events never authorize. XI2 alone provides provenance.
            if (ev->xbutton.send_event) return -1;
            break;
        case KeyPress:
            if (XLookupKeysym(&ev->xkey,0)==XK_Escape) return -1;
            break;
        case DestroyNotify:
            request.window=None;
            return -1;
        case UnmapNotify: case ClientMessage:
            return -1;
    }
    return 0;
}

static int capture_tick(void) {
    Display *d=request.display;
    int64_t now=milliseconds();
    if (now<0 || now>=request.deadline || !bd_linux_display()) return -1;
    if (!request.settle) {
        for (int i=0; i<48 && XPending(d); ++i) {
            XEvent event;
            XNextEvent(d,&event);
            int decision=prompt_event(&event,now);
            if (decision<0 || request_error) return -1;
            if (decision==1) {
                // Both the native prompt and the overlay must be absent before
                // the compositor has a chance to present the next desktop frame.
                dismiss_prompt();
                request.settle=milliseconds()+SETTLE_MS;
                break;
            }
        }
        return 0;
    }
    if (now<request.settle) return 0;
    if (!bd_linux_suspended() || !screen_available(d) || request.width!=bd_linux_width() ||
        request.height!=bd_linux_height() || request_error) return -2;
    XImage *image=XGetImage(d,DefaultRootWindow(d),0,0,request.width,request.height,
                            AllPlanes,ZPixmap);
    if (!image) return -2;
    int ok=!request_error && encode_image(image,&request.jpeg,&request.size);
    wipe_bytes(image->data,(size_t)image->bytes_per_line*image->height);
    XDestroyImage(image);
    if (!ok) return -2;
    end_dialog();
    return 1;
}

int32_t bd_linux_capture_poll(void) {
    if (request.jpeg) return 1;
    if (!request.display) return -1;
    request_error=0;
    XErrorHandler prior=XSetErrorHandler(x11_error);
    int status=capture_tick();
    if (request_error) status=-2;
    if (status<0) bd_linux_capture_cancel();
    XSetErrorHandler(prior);
    return status;
}

int32_t bd_linux_capture_size(void) {
    return request.jpeg?(int32_t)request.size:0;
}

int32_t bd_linux_capture_copy(uint8_t *out, uint64_t capacity) {
    if (!out || !request.jpeg || capacity<request.size) return -1;
    int32_t size=(int32_t)request.size;
    memcpy(out,request.jpeg,request.size);
    bd_linux_capture_cancel();
    return size;
}
