using System;
using System.Drawing;
using System.Linq;
using System.Reflection;
using System.Windows.Forms;

internal static class SetupHeaderTests {
    [STAThread]
    static void Main() {
        Application.EnableVisualStyles();
        var texts=(string[][])typeof(WindowsInstaller).GetField("Texts",
            BindingFlags.Static|BindingFlags.NonPublic).GetValue(null);
        int checks=0;
        foreach(float scale in new[]{1f,1.25f,1.5f,1.75f,2f})
        using(var font=new Font(SystemFonts.MessageBoxFont.FontFamily,
                                SystemFonts.MessageBoxFont.Size*scale))
        using(var layout=new TableLayoutPanel { ColumnCount=1, RowCount=2, Font=font }) {
            layout.RowStyles.Add(new RowStyle(SizeType.AutoSize));
            layout.RowStyles.Add(new RowStyle(SizeType.Percent,100));
            var selector=new ComboBox { DropDownStyle=ComboBoxStyle.DropDownList };
            selector.Items.AddRange(texts.Select(t=>t[0]).Cast<object>().ToArray());
            var header=new SetupHeader(selector);
            layout.Controls.Add(header,0,0);
            layout.Controls.Add(new Panel(),0,1);
            foreach(int width in new[]{320,420,740,1060}) {
                layout.Size=new Size((int)(width*scale),(int)(480*scale));
                for(int i=0;i<texts.Length;i++) {
                    selector.SelectedIndex=i;
                    layout.PerformLayout();
                    header.PerformLayout();
                    var mark=header.Mark;
                    var box=mark.Artwork;
                    var labelWidth=TextRenderer.MeasureText(texts[i][0],font).Width;
                    if(box.Width<100*scale || Math.Abs(box.Width/box.Height-684f/164)>0.001 ||
                       box.Bottom>mark.Height+.01 || box.Right>mark.Width+.01 ||
                       mark.Right>=selector.Left || selector.Right>header.Width ||
                       selector.Bottom>header.Height || labelWidth+SystemInformation.VerticalScrollBarWidth*scale>selector.Width)
                        throw new Exception(String.Format("Layout {0} x{1} {2}: {3} {4} {5}",
                            width,scale,texts[i][0],header.Size,box,selector.Bounds));
                    checks++;
                }
            }
        }
        Console.WriteLine("SETUP_HEADER_OK layouts={0} languages={1} simulatedScales=5",checks,texts.Length);
    }
}
