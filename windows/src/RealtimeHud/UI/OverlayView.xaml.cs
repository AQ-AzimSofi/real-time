using System.Windows.Controls;

namespace RealtimeHud.UI;

public partial class OverlayView : UserControl
{
    public OverlayView(OverlayViewModel viewModel)
    {
        DataContext = viewModel;
        InitializeComponent();
    }

    /// <summary>Follows new lines, unless the reader has scrolled back in edit mode.</summary>
    private void KeepNewestVisible(object sender, ScrollChangedEventArgs change)
    {
        if (change.ExtentHeightChange == 0 && change.ViewportHeightChange == 0) return;
        var viewer = (ScrollViewer)change.OriginalSource;
        var previousEnd = change.ExtentHeight - change.ExtentHeightChange - (change.ViewportHeight - change.ViewportHeightChange);
        var wasAtEnd = change.VerticalOffset - change.VerticalChange >= previousEnd - 2;
        if (wasAtEnd || !((OverlayViewModel)DataContext).IsInteractive) viewer.ScrollToEnd();
    }
}
