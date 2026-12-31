// Standalone C checks. Link with cairo-xlib x11 xext xrender and libm.
// The --x11 path is for a disposable Xvfb display.
#include "overlay.c"
#include <assert.h>

static const uint8_t note[]="Export the report here. UTF-8: résumé ✓";
static const int kinds[]={1,2,3,4,5,6,17};

static void test_paint(void) {
    overlay.width=640; overlay.height=360;
    for (size_t i=0; i<sizeof kinds/sizeof *kinds; ++i) {
        cairo_surface_t *s=cairo_image_surface_create(CAIRO_FORMAT_ARGB32,640,360);
        cairo_t *cr=cairo_create(s);
        render_guide(cr,kinds[i],0.5,0.5,0.18,0.14,0,note,sizeof note-1);
        assert(cairo_status(cr)==CAIRO_STATUS_SUCCESS);
        cairo_destroy(cr);
        cairo_surface_flush(s);
        const uint32_t *p=(const uint32_t *)cairo_image_surface_get_data(s);
        int stride=cairo_image_surface_get_stride(s)/4;
        int painted=0;
        for (int y=0; y<360; ++y) {
            for (int x=0; x<640; ++x) painted+=(p[y*stride+x]>>24)!=0;
        }
        assert(!p[0] && painted>60 && painted<640*360/2);
        if (kinds[i]==4) assert((p[180*stride+320]>>24)>90 && (p[180*stride+320]>>24)<110);
        if (kinds[i]==3 || kinds[i]==5) assert(!p[180*stride+320]);
        cairo_surface_destroy(s);
    }
    bd_linux_close();
    assert(bd_linux_poll(0)==-1);
}

static void test_display(void) {
    assert(bd_linux_open()==1);
    assert(bd_linux_width()>0 && bd_linux_height()>0);
    Display *d=overlay.display;
    Window win=overlay.window;
    Window focus; int revert;
    XGetInputFocus(d,&focus,&revert);
    for (size_t i=0; i<sizeof kinds/sizeof *kinds; ++i) {
        bd_linux_draw(kinds[i],0.5,0.5,0,0,0,note,sizeof note-1);
        XSync(d,False);
        assert(bd_linux_poll(1)==0);
        XWindowAttributes a;
        assert(XGetWindowAttributes(d,win,&a) && a.map_state==IsViewable);
        int count=0,order=0;
        XRectangle *r=XShapeGetRectangles(d,win,ShapeInput,&count,&order);
        assert(count==0);
        if (r) XFree(r);
        if (overlay.mask) {
            r=XShapeGetRectangles(d,win,ShapeBounding,&count,&order);
            assert(count>0);
            if (r) XFree(r);
        }
    }
    Window now;
    XGetInputFocus(d,&now,&revert);
    assert(now==focus);
    bd_linux_draw(7,0,0,0,0,0,NULL,0);
    XWindowAttributes a;
    assert(XGetWindowAttributes(d,win,&a) && a.map_state==IsUnmapped);
    bd_linux_close();
    bd_linux_close();
}

int main(int argc, char **argv) {
    test_paint();
    puts("All seven guide types rendered offscreen.");
    if (argc==2 && !strcmp(argv[1],"--x11")) {
        test_display();
        puts("X11 mapping, click-through, focus and clear passed.");
    }
    return 0;
}
