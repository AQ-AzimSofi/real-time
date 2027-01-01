using System.Buffers.Binary;
using System.Runtime.InteropServices;
using NAudio.Dsp;
using NAudio.Wave;

namespace RealtimeHud.Audio;

/// <summary>Converts captured audio to 16 kHz mono float samples, the format every consumer takes.</summary>
public sealed class SpeechResampler
{
    public const int SampleRate = 16_000;

    private readonly WaveFormat source;
    private readonly WdlResampler resampler = new();

    public SpeechResampler(WaveFormat source)
    {
        if (source.BitsPerSample is not (16 or 32))
        {
            throw new NotSupportedException($"Unsupported audio format: {source}");
        }
        this.source = source;
        resampler.SetMode(interp: true, filtercnt: 0, sinc: true);
        resampler.SetFeedMode(true);
        resampler.SetRates(source.SampleRate, SampleRate);
    }

    public float[] Convert(ReadOnlySpan<byte> captured)
    {
        var mono = ToMono(captured);
        if (mono.Length == 0) return [];

        resampler.ResamplePrepare(mono.Length, 1, out var input);
        mono.CopyTo(input);
        var maxFrames = (int)((long)mono.Length * SampleRate / source.SampleRate) + 32;
        var output = new float[maxFrames];
        var frames = resampler.ResampleOut(output, mono.Length, maxFrames, 1, flush: false);
        return output[..frames];
    }

    /// <summary>
    /// Only the front pair is averaged: on a surround output, calls play on left and right,
    /// so averaging all channels would make them several times quieter.
    /// </summary>
    private float[] ToMono(ReadOnlySpan<byte> captured)
    {
        var samples = Decode(captured);
        var channels = source.Channels;
        var frames = samples.Length / channels;
        var mono = new float[frames];
        for (var frame = 0; frame < frames; frame++)
        {
            var first = samples[frame * channels];
            mono[frame] = channels == 1 ? first : (first + samples[frame * channels + 1]) / 2;
        }
        return mono;
    }

    private float[] Decode(ReadOnlySpan<byte> captured)
    {
        if (source.BitsPerSample == 32) return MemoryMarshal.Cast<byte, float>(captured).ToArray();

        var values = MemoryMarshal.Cast<byte, short>(captured);
        var samples = new float[values.Length];
        for (var index = 0; index < values.Length; index++) samples[index] = values[index] / 32_768f;
        return samples;
    }
}

public static class Pcm16
{
    public static byte[] FromSamples(ReadOnlySpan<float> samples)
    {
        var pcm = new byte[samples.Length * 2];
        for (var index = 0; index < samples.Length; index++)
        {
            var value = (short)(Math.Clamp(samples[index], -1f, 1f) * short.MaxValue);
            BinaryPrimitives.WriteInt16LittleEndian(pcm.AsSpan(index * 2), value);
        }
        return pcm;
    }
}
