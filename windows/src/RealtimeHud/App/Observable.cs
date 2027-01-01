using System.ComponentModel;
using System.Runtime.CompilerServices;

namespace RealtimeHud.App;

public abstract class Observable : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    protected void Set<T>(ref T field, T value, [CallerMemberName] string name = "")
    {
        if (EqualityComparer<T>.Default.Equals(field, value)) return;
        field = value;
        Notify(name);
    }

    protected virtual void Notify(string name) => PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
}
