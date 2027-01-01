using System.ComponentModel;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using Microsoft.Win32;
using RealtimeHud.App;
using RealtimeHud.Session;
using Screen = System.Windows.Forms.Screen;

namespace RealtimeHud.UI;

/// <summary>
/// Borderless HUD pinned to a corner of the chosen screen: above other windows, hidden from screen sharing,
/// and click-through until edit mode is on.
/// </summary>
public sealed class OverlayWindow : Window
{
    private const int MarginPixels = 12;

    private readonly OverlayViewModel viewModel;
    private readonly AppSettings settings;
    private readonly bool isCapturable;
    private readonly DispatcherTimer clock = new() { Interval = TimeSpan.FromSeconds(1) };

    public OverlayWindow(OverlayViewModel viewModel, bool isCapturable = false)
    {
        this.viewModel = viewModel;
        this.isCapturable = isCapturable;
        settings = viewModel.Settings;
        Title = "Realtime HUD";
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowInTaskbar = false;
        ShowActivated = false;
        SizeToContent = SizeToContent.WidthAndHeight;
        Content = new OverlayView(viewModel);

        SizeChanged += (_, _) => Pin();
        DpiChanged += (_, _) => Dispatcher.BeginInvoke(Pin);
        MouseLeftButtonDown += (_, _) => DragMove();
        settings.PropertyChanged += OnSettingChanged;
        viewModel.Session.PropertyChanged += OnSessionChanged;
        SystemEvents.DisplaySettingsChanged += OnDisplaysChanged;
        clock.Tick += (_, _) => OnClockTick();
        clock.Start();
    }

    private nint Handle => new WindowInteropHelper(this).Handle;

    private Screen TargetScreen =>
        Screen.AllScreens.FirstOrDefault(screen => screen.DeviceName == settings.OverlayScreen) ?? Screen.PrimaryScreen!;

    public void ToggleInteractive()
    {
        viewModel.IsInteractive = !viewModel.IsInteractive;
        ApplyClickThrough();
        if (!viewModel.IsInteractive) return;
        ShowPinned();
        NativeMethods.SetForegroundWindow(Handle);
    }

    public void SetPreview(bool isPreviewing)
    {
        viewModel.IsPreviewing = isPreviewing;
        if (isPreviewing) ShowPinned();
    }

    public void ToggleVisible()
    {
        if (!IsVisible)
        {
            ShowPinned();
            return;
        }
        Hide();
    }

    public void ShowPinned()
    {
        Show();
        Pin();
    }

    protected override void OnSourceInitialized(EventArgs args)
    {
        base.OnSourceInitialized(args);
        ApplyClickThrough();
        if (isCapturable) return;
        if (NativeMethods.SetWindowDisplayAffinity(Handle, NativeMethods.ExcludeFromCapture)) return;
        viewModel.Session.Announce("Warning: the overlay is visible in screen sharing on this version of Windows");
    }

    protected override void OnClosed(EventArgs args)
    {
        clock.Stop();
        SystemEvents.DisplaySettingsChanged -= OnDisplaysChanged;
        base.OnClosed(args);
    }

    private void OnDisplaysChanged(object? sender, EventArgs args) => Dispatcher.BeginInvoke(Pin);

    private void OnSettingChanged(object? sender, PropertyChangedEventArgs change)
    {
        if (change.PropertyName is nameof(AppSettings.OverlayScreen) or nameof(AppSettings.OverlayCorner)) Pin();
    }

    private void OnSessionChanged(object? sender, PropertyChangedEventArgs change)
    {
        if (change.PropertyName == nameof(SessionController.IsRunning) && viewModel.Session.IsRunning) ShowPinned();
    }

    /// <summary>Apps that go full screen can cover topmost windows opened earlier, so the order is renewed every second.</summary>
    private void OnClockTick()
    {
        if (!IsVisible) return;
        viewModel.RefreshClock();
        const uint keepPosition = 0x0002;
        NativeMethods.SetWindowPos(Handle, NativeMethods.Topmost, 0, 0, 0, 0, NativeMethods.NoSizeNoActivate | keepPosition);
    }

    private void ApplyClickThrough()
    {
        var always = NativeMethods.StyleToolWindow;
        var whenLocked = NativeMethods.StyleTransparent | NativeMethods.StyleNoActivate;
        var current = NativeMethods.GetWindowLong(Handle, NativeMethods.ExtendedStyleIndex) & ~whenLocked;
        var style = viewModel.IsInteractive ? current | always : current | always | whenLocked;
        NativeMethods.SetWindowLong(Handle, NativeMethods.ExtendedStyleIndex, style);
    }

    /// <summary>Works in physical pixels, because each monitor can have its own scale.</summary>
    private void Pin()
    {
        if (Handle == 0 || !NativeMethods.GetWindowRect(Handle, out var rect)) return;
        var area = TargetScreen.WorkingArea;
        var corner = settings.OverlayCorner;
        var isLeft = corner is OverlayCorner.TopLeft or OverlayCorner.BottomLeft;
        var isTop = corner is OverlayCorner.TopLeft or OverlayCorner.TopRight;
        var x = isLeft ? area.Left + MarginPixels : area.Right - (rect.Right - rect.Left) - MarginPixels;
        var y = isTop ? area.Top + MarginPixels : area.Bottom - (rect.Bottom - rect.Top) - MarginPixels;
        NativeMethods.SetWindowPos(Handle, NativeMethods.Topmost, x, y, 0, 0, NativeMethods.NoSizeNoActivate);
    }
}
