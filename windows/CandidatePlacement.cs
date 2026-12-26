using System;
using System.Drawing;

internal static class CandidatePlacement
{
    internal static Rectangle Place(Rectangle area, Rectangle panel, Rectangle caret, Size size, int gap)
    {
        panel = Rectangle.Intersect(area, panel);
        if (panel.Width <= 0 || panel.Height <= 0 || size.Width <= 0 || size.Height <= 0 ||
            size.Width > area.Width || size.Height > area.Height || gap < 0) return Rectangle.Empty;

        // Protect the whole typing line, including when Windows reports a zero-width caret.
        bool hasCaret = caret.Height > 0 && caret.Left < area.Right && caret.Right >= area.Left &&
            caret.Top < area.Bottom && caret.Bottom > area.Top;
        int lineTop = hasCaret ? caret.Top - gap : area.Bottom;
        int lineBottom = hasCaret ? caret.Bottom + gap : area.Bottom;
        // Near the taskbar the IME may have flipped above an unreported caret.
        int reserve = hasCaret ? 0 : Math.Max(24, 4 * gap);
        int x = Math.Min(panel.Left, area.Right - size.Width);
        int below = panel.Bottom + gap;
        if (below + size.Height + reserve <= area.Bottom &&
            (below + size.Height <= lineTop || below >= lineBottom))
            return new Rectangle(x, below, size.Width, size.Height);

        int side = panel.Right + gap;
        if (side + size.Width > area.Right) side = panel.Left - gap - size.Width;
        if (side >= area.Left)
        {
            int y = Math.Min(panel.Top, area.Bottom - size.Height);
            if (y < lineBottom && y + size.Height > lineTop)
                y = lineTop - size.Height >= area.Top ? lineTop - size.Height : lineBottom;
            if (y + size.Height <= area.Bottom) return new Rectangle(side, y, size.Width, size.Height);
        }

        // A wide panel may leave neither side free. If no caret is available,
        // leave an extra line above the IME for the text being composed.
        int above = panel.Top - gap - size.Height - reserve;
        if (above < lineBottom && above + size.Height > lineTop) above = lineTop - size.Height;
        if (above >= area.Top) return new Rectangle(x, above, size.Width, size.Height);

        below = Math.Max(below, lineBottom);
        return below + size.Height <= area.Bottom
            ? new Rectangle(x, below, size.Width, size.Height) : Rectangle.Empty;
    }
}
