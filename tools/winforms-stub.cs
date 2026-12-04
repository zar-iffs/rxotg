using System;
using System.Collections.Generic;
using System.Drawing;
namespace System.Windows.Forms {
  public class FlatApp { public int BorderSize { get; set; } public Color BorderColor { get; set; } }
  public class ControlCollection : List<Control> {
    public Control this[string name] { get { foreach (var c in this) if (c.Name == name) return c; return null; } }
    public new void Add(Control c) { base.Add(c); }
  }
  public class Control {
    public string Name = ""; public string Text = ""; public object Tag; public string AccessibleName = "";
    public bool Visible = true; public bool Enabled = true; public object Font; public Color BackColor; public Color ForeColor;
    public int Left, Top, Width, Height; public bool AutoScroll; public Size AutoScrollMinSize; public bool UseMnemonic = true; public string TextAlign; public bool AutoSize;
    public Point Location { get { return new Point(Left, Top); } set { Left = value.X; Top = value.Y; } }
    public ControlCollection Controls = new ControlCollection(); public Control Parent;
    public static string FocusedName = "";
    public void SetBounds(int x, int y, int w, int h) { Left = x; Top = y; Width = w; Height = h; }
    public void Focus() { FocusedName = Name; }
    public string FlatStyle; public FlatApp FlatAppearance = new FlatApp(); public bool UseVisualStyleBackColor;
    public IntPtr Handle { get { return IntPtr.Zero; } }
    public event EventHandler Click; public event EventHandler TextChanged; public event EventHandler Leave;
    public event EventHandler CheckedChanged; public event EventHandler LinkClicked; public event EventHandler Shown;
    public void PerformClick() { if (Enabled && Click != null) Click(this, EventArgs.Empty); if (Enabled && LinkClicked != null) LinkClicked(this, EventArgs.Empty); }
    public void RaiseLeave() { if (Leave != null) Leave(this, EventArgs.Empty); }
    protected void FireText() { if (TextChanged != null) TextChanged(this, EventArgs.Empty); }
    protected void FireChecked() { if (CheckedChanged != null) CheckedChanged(this, EventArgs.Empty); }
    protected void FireShown() { if (Shown != null) Shown(this, EventArgs.Empty); }
    public void Add_Dummy() {}
  }
  public class Panel : Control {}
  public class Label : Control {}
  public class PictureBox : Control { public string SizeMode; public string ImageLocation; }
  public class Button : Control {}
  public class ProgressBar : Control { public string Style; public int MarqueeAnimationSpeed; }
  public class LinkLabel : Control { public Color LinkColor, ActiveLinkColor, VisitedLinkColor; public string LinkBehavior; }
  public class TextBox : Control {
    private string _t = ""; public bool ReadOnly; public int MaxLength = 32767;
    public new string Text { get { return _t; } set { if (_t != value) { _t = value; FireText(); } } }
  }
  public class CheckBox : Control {
    private bool _c; public bool Checked { get { return _c; } set { if (_c != value) { _c = value; FireChecked(); } } }
  }
  public class Form : Control {
    public SizeF AutoScaleDimensions; public string AutoScaleMode; public Size ClientSize; public string StartPosition;
    public bool MaximizeBox; public string FormBorderStyle; public Control AcceptButton; public bool UseWaitCursor; public bool Closed;
    public string ShowDialog() { FireShown(); return "OK"; }
    public void Close() { Closed = true; }
    public void Dispose() {}
  }
  public class FolderBrowserDialog { public string SelectedPath = ""; public string ShowDialog() { return "Cancel"; } }
  public static class Application { public static int DoEvents() { return 0; } public static void EnableVisualStyles() {} public static int CompatCalls; public static bool CompatValue = true; public static void SetCompatibleTextRenderingDefault(bool b) { CompatCalls++; CompatValue = b; } }
  public static class MessageBox { public static string Answer = "Yes"; public static string Show(string a, string b, string c, string d) { return Answer; } }
}
