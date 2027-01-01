using System.Globalization;
using System.Windows;
using System.Windows.Data;
using RealtimeHud.Audio;
using RealtimeHud.Intelligence;

namespace RealtimeHud.UI;

public abstract class OneWayConverter<T> : IValueConverter
{
    public object Convert(object? value, Type targetType, object? parameter, CultureInfo culture) => Convert((T?)value);

    public object ConvertBack(object? value, Type targetType, object? parameter, CultureInfo culture) => throw new NotSupportedException();

    protected abstract object Convert(T? value);
}

public sealed class TextToVisibilityConverter : OneWayConverter<string>
{
    protected override object Convert(string? value) => string.IsNullOrEmpty(value) ? Visibility.Collapsed : Visibility.Visible;
}

public sealed class SpeakerLabelConverter : OneWayConverter<Speaker>
{
    protected override object Convert(Speaker value) => value.Label();
}

public sealed class TermTextConverter : OneWayConverter<Term>
{
    public static readonly TermTextConverter Instance = new();

    protected override object Convert(Term? value)
    {
        if (value is null) return "";
        var reading = string.IsNullOrEmpty(value.Reading) ? "" : $"（{value.Reading}）";
        return $"{value.Word}{reading} — {value.Meaning}";
    }
}
