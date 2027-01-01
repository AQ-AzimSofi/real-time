namespace RealtimeHud.Audio;

public enum Speaker
{
    Me,
    Them,
}

public static class SpeakerNames
{
    public static string Label(this Speaker speaker) => speaker == Speaker.Me ? "自分" : "相手";

    public static string FileName(this Speaker speaker) => speaker == Speaker.Me ? "me" : "them";
}
