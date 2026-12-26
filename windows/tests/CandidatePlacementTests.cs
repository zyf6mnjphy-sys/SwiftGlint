using System;
using System.Drawing;

internal static class CandidatePlacementTests
{
    static void Check(string name, Rectangle area, Rectangle panel, Rectangle caret, Rectangle expected)
    {
        var actual = CandidatePlacement.Place(area, panel, caret, new Size(240, 46), 8);
        if (actual != expected)
            throw new Exception(name + " expected " + expected + ", got " + actual);
    }

    internal static void Run()
    {
        var area = new Rectangle(0, 0, 1000, 700);
        Check("Below the list", area, new Rectangle(250, 210, 350, 50),
            new Rectangle(250, 180, 1, 20), new Rectangle(250, 268, 240, 46));
        Check("Negative monitor coordinates", new Rectangle(-1920, -1080, 1920, 1080),
            new Rectangle(-180, -500, 120, 40), Rectangle.Empty, new Rectangle(-240, -452, 240, 46));
        Check("Right at bottom edge", area, new Rectangle(230, 640, 420, 52),
            Rectangle.Empty, new Rectangle(658, 640, 240, 46));
        Check("Space for HUD only, unknown caret", area, new Rectangle(230, 592, 420, 52),
            Rectangle.Empty, new Rectangle(658, 592, 240, 46));
        Check("Left at bottom right", area, new Rectangle(620, 646, 350, 48),
            Rectangle.Empty, new Rectangle(372, 646, 240, 46));
        Check("IME above typing line", area, new Rectangle(220, 350, 300, 32),
            new Rectangle(220, 388, 0, 18), new Rectangle(528, 334, 240, 46));
        Check("Above the typing line", area, new Rectangle(0, 640, 1000, 50),
            new Rectangle(300, 615, 2, 20), new Rectangle(0, 561, 240, 46));
        Check("Below the typing line", new Rectangle(0, 0, 300, 190), new Rectangle(0, 30, 300, 40),
            new Rectangle(60, 75, 1, 20), new Rectangle(0, 103, 240, 46));
        Check("No safe space", new Rectangle(0, 0, 260, 90), new Rectangle(0, 28, 260, 40),
            Rectangle.Empty, Rectangle.Empty);
    }
}
