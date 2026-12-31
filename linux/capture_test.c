// Build as one TU linked with cairo-xlib x11 xext xrender xi libjpeg xtst.
// Run with no arguments for the in-memory fixture. The dialog checks require
// BLOODDRIVE_XVFB_TEST=1 xvfb-run -a ./capture_test --x11 on an isolated Xvfb.
#define _POSIX_C_SOURCE 200809L
#include <assert.h>
#include <time.h>
#include <stdlib.h>
#include <X11/Xlib.h>
#include <X11/extensions/XTest.h>
#include "overlay.c"

// The test executable cannot read display pixels, even if a regression were
// to turn a rejected button event into an approval.
static XImage *forbidden_read(void) { abort(); }
#define XGetImage(...) forbidden_read()
#include "capture.c"
#undef XGetImage

static void test_jpeg(void) {
    uint32_t *pixels=calloc(2560*64,sizeof *pixels);
    assert(pixels);
    for (int i=0; i<2560*64; ++i) pixels[i]=0xeb2846;
    XImage fixture={0};
    fixture.data=(char *)pixels;
    fixture.width=2560; fixture.height=64; fixture.depth=24;
    fixture.format=ZPixmap; fixture.bits_per_pixel=32;
    fixture.byte_order=LSBFirst; fixture.bitmap_unit=32;
    fixture.bitmap_pad=32; fixture.bitmap_bit_order=LSBFirst;
    fixture.red_mask=0xff0000; fixture.green_mask=0xff00; fixture.blue_mask=0xff;
    assert(XInitImage(&fixture));
    unsigned char *jpeg=NULL;
    unsigned long length=0;
    assert(encode_image(&fixture,&jpeg,&length));
    assert(length>2 && length<=MAX_JPEG && jpeg[0]==0xff && jpeg[1]==0xd8);
    struct jpeg_decompress_struct decoder={0};
    struct jpeg_error_mgr err;
    decoder.err=jpeg_std_error(&err);
    jpeg_create_decompress(&decoder);
    jpeg_mem_src(&decoder,jpeg,length);
    assert(jpeg_read_header(&decoder,TRUE)==JPEG_HEADER_OK);
    assert(decoder.image_width==1920 && decoder.image_height==48);
    jpeg_start_decompress(&decoder);
    unsigned char rgb[1920*3]; JSAMPROW row=rgb;
    assert(jpeg_read_scanlines(&decoder,&row,1)==1);
    assert(rgb[0]>225 && rgb[1]<50 && rgb[2]>60 && rgb[2]<80);
    jpeg_destroy_decompress(&decoder);
    free(pixels); free(jpeg);
    assert(bd_linux_capture_size()==0);
    assert(bd_linux_capture_copy(rgb,sizeof rgb)==-1);
    assert(bd_linux_capture_poll()==-1);
}

static int xvfb_device(Display *d) {
    int count=0, found=0;
    XIDeviceInfo *info=XIQueryDevice(d,XIAllDevices,&count);
    if (!info) return 0;
    for (int i=0;i<count;++i)
        if (info[i].name && strstr(info[i].name,"Xvfb")) found=1;
    XIFreeDeviceInfo(info);
    return found;
}

static void start_request(void) {
    assert(bd_linux_capture_begin());
    assert(!bd_linux_capture_begin());
    assert(bd_linux_suspended() && request.display && request.window);
    XSync(request.display,False);
    assert(bd_linux_capture_poll()==0 && request.visible && request.painted);
    XWindowAttributes a;
    assert(XGetWindowAttributes(overlay.display,overlay.window,&a) && a.map_state==IsUnmapped);
    assert(bd_linux_capture_size()==0);
}

static void assert_denied(void) {
    assert(!request.window && !request.display && !request.jpeg && !overlay.suspended);
    assert(bd_linux_capture_size()==0 && bd_linux_capture_poll()==-1);
    XWindowAttributes a;
    assert(XGetWindowAttributes(overlay.display,overlay.window,&a) && a.map_state==IsViewable);
}

static void test_prompt(void) {
    const char *opt=getenv("BLOODDRIVE_XVFB_TEST");
    if (!opt || strcmp(opt,"1") || !bd_linux_open() || !xvfb_device(overlay.display)) {
        fputs("Requires isolated Xvfb and BLOODDRIVE_XVFB_TEST=1.\n",stderr);
        exit(2);
    }
    assert(bd_linux_capture_supported());
    bd_linux_draw(1,0.5,0.5,0,0,0,NULL,0);
    start_request();
    bd_linux_capture_cancel(); assert_denied();
    start_request();
    XDestroyWindow(request.display,request.window);
    XSync(request.display,False);
    bd_linux_capture_cancel(); assert_denied();
    start_request();
    XEvent esc={0};
    esc.xkey.type=KeyPress;
    esc.xkey.window=request.window;
    esc.xkey.display=request.display;
    esc.xkey.keycode=XKeysymToKeycode(request.display,XK_Escape);
    assert(XSendEvent(request.display,request.window,False,KeyPressMask,&esc));
    XSync(request.display,False);
    assert(bd_linux_capture_poll()==-1); assert_denied();
    start_request();
    request.deadline=milliseconds();
    assert(bd_linux_capture_poll()==-1); assert_denied();
    start_request();
    XEvent ev={0};
    ev.xbutton.type=ButtonPress;
    ev.xbutton.window=request.window;
    ev.xbutton.button=Button1;
    ev.xbutton.x=SHARE_X+12; ev.xbutton.y=SHARE_Y+12;
    assert(XSendEvent(request.display,request.window,False,ButtonPressMask,&ev));
    XSync(request.display,False);
    assert(bd_linux_capture_poll()==-1); assert_denied();

    // XTEST events can lack send_event. Confirm they are rejected even after
    // the normal arming delay, without granting any artificial permission.
    start_request();
    struct timespec wait={0,(ARM_MS+100)*1000000L};
    nanosleep(&wait,NULL);
    int x=0,y=0; Window child=None;
    assert(XTranslateCoordinates(request.display,request.window,DefaultRootWindow(request.display),
        SHARE_X+15,SHARE_Y+15,&x,&y,&child));
    assert(XTestFakeMotionEvent(request.display,DefaultScreen(request.display),x,y,CurrentTime));
    assert(XTestFakeButtonEvent(request.display,Button1,True,CurrentTime));
    assert(XTestFakeButtonEvent(request.display,Button1,False,CurrentTime));
    XSync(request.display,False);
    assert(bd_linux_capture_poll()==-1); assert_denied();
    bd_linux_close();
}

int main(int argc, char **argv) {
    test_jpeg();
    puts("Synthetic JPEG resize and RGB channels passed.");
    if (argc==2 && !strcmp(argv[1],"--x11")) {
        test_prompt();
        puts("Xvfb prompt, timeout, cancel, close, Escape, XSendEvent and XTEST denials passed.");
    }
    return 0;
}
