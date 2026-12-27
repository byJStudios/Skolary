using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

// One vector asset, including the terminal cursor and byline. No font fallback.
internal sealed class SetupMark : Control {
    private readonly List<GraphicsPath> paths = new List<GraphicsPath>();
    private GraphicsPath current;
    private PointF point;
    private float dx, dy;

    internal SetupMark() {
        DoubleBuffered = true;
        ResizeRedraw = true;
        AccessibleName = "Skolary by JStudios";
        AccessibleRole = AccessibleRole.Graphic;
        TabStop = false;
        SetupGeometry.Draw(this);
    }

    internal void Begin(float x, float y) {
        dx=x+8; dy=y+8;
        current = new GraphicsPath(FillMode.Alternate);
    }
    internal void moveTo(float x, float y) {
        current.StartFigure();
        point = new PointF(x+dx,y+dy);
    }
    internal void lineTo(float x, float y) {
        var next = new PointF(x+dx,y+dy);
        current.AddLine(point,next);
        point=next;
    }
    internal void quadraticBezierTo(float x, float y, float endX, float endY) {
        var next = new PointF(endX+dx,endY+dy);
        // GDI+ takes cubics. Degree elevation preserves the quadratic curve.
        current.AddBezier(point,
            new PointF((point.X+2*(x+dx))/3,(point.Y+2*(y+dy))/3),
            new PointF((next.X+2*(x+dx))/3,(next.Y+2*(y+dy))/3),next);
        point=next;
    }
    internal void close() { current.CloseFigure(); }
    internal void Fill() { paths.Add(current); }

    internal RectangleF Artwork {
        get {
            float scale=Math.Min(ClientSize.Width/684f,ClientSize.Height/164f);
            return new RectangleF(0,(ClientSize.Height-164*scale)/2,684*scale,164*scale);
        }
    }
    protected override void OnPaint(PaintEventArgs e) {
        base.OnPaint(e);
        var box=Artwork;
        if(box.Width<=0) return;
        var state=e.Graphics.Save();
        try {
            e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
            e.Graphics.TranslateTransform(box.Left,box.Top);
            e.Graphics.ScaleTransform(box.Width/684f,box.Height/164f);
            using(var brush=new SolidBrush(ForeColor))
                foreach(var path in paths) e.Graphics.FillPath(brush,path);
        } finally { e.Graphics.Restore(state); }
    }
    protected override void Dispose(bool disposing) {
        if(disposing) {
            foreach(var path in paths) path.Dispose();
            paths.Clear();
        }
        base.Dispose(disposing);
    }
}

internal sealed class SetupHeader : Panel {
    internal readonly SetupMark Mark = new SetupMark();
    private readonly ComboBox selector;
    internal SetupHeader(ComboBox language) {
        selector=language;
        Controls.Add(Mark);
        Controls.Add(selector);
        Dock=DockStyle.Fill;
        AutoSize=true;
        AutoSizeMode=AutoSizeMode.GrowAndShrink;
    }
    private int Unit { get { return Math.Max(12,Font.Height); } }
    public override Size GetPreferredSize(Size proposed) {
        return new Size(0, Math.Max(4*Unit,selector.PreferredHeight+Unit));
    }
    protected override void OnLayout(LayoutEventArgs e) {
        base.OnLayout(e);
        if(selector==null) return;
        int w=ClientSize.Width, h=ClientSize.Height;
        int languageWidth=Math.Min(w/2,Math.Max(10*Unit,selector.PreferredHeight*5));
        selector.SetBounds(w-languageWidth,Math.Max(0,(h-selector.PreferredHeight)/2),
                           languageWidth,selector.PreferredHeight);
        Mark.SetBounds(0,0,Math.Max(0,w-languageWidth-Unit),h);
    }
}
