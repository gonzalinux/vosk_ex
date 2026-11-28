defmodule VoskEx.WavTest do
  use ExUnit.Case, async: true

  alias VoskEx.Wav

  @fixture "test/fixtures/127389__acclivity__thetimehascome.wav"

  # Builds a WAV binary from a list of {id, body} chunks.
  defp wav(chunks) do
    body =
      for {id, data} <- chunks, into: "" do
        pad = if rem(byte_size(data), 2) == 1, do: <<0>>, else: ""
        <<id::binary-4, byte_size(data)::little-32, data::binary, pad::binary>>
      end

    <<"RIFF", byte_size(body) + 4::little-32, "WAVE", body::binary>>
  end

  defp fmt(opts \\ []) do
    format = Keyword.get(opts, :format, 1)
    channels = Keyword.get(opts, :channels, 1)
    rate = Keyword.get(opts, :rate, 16_000)
    bits = Keyword.get(opts, :bits, 16)
    align = div(channels * bits, 8)

    {"fmt ",
     <<format::little-16, channels::little-16, rate::little-32, rate * align::little-32,
       align::little-16, bits::little-16>>}
  end

  @pcm <<1, 0, 2, 0, 3, 0, 4, 0>>

  test "parses a plain 44-byte-header WAV" do
    assert {:ok, %{pcm: @pcm, sample_rate: 16_000, channels: 1, bits_per_sample: 16}} =
             Wav.parse(wav([fmt(), {"data", @pcm}]))
  end

  test "skips extra chunks such as LIST, as written by ffmpeg" do
    list = {"LIST", "INFOISFT" <> <<14::little-32>> <> "Lavf62.12.103" <> <<0>>}
    assert {:ok, %{pcm: @pcm}} = Wav.parse(wav([fmt(), list, {"data", @pcm}]))
  end

  test "honors the pad byte after an odd-sized chunk" do
    assert {:ok, %{pcm: @pcm}} = Wav.parse(wav([fmt(), {"odd ", "abc"}, {"data", @pcm}]))
  end

  test "keeps the file's sample rate" do
    assert {:ok, %{sample_rate: 8000}} = Wav.parse(wav([fmt(rate: 8000), {"data", @pcm}]))
  end

  test "falls back to the available bytes when the data size is unset or too large" do
    for size <- [0, 0xFFFFFFFF] do
      {"fmt ", fmt_body} = fmt()
      data = <<"RIFF", 0::32, "WAVE", "fmt ", 16::little-32, fmt_body::binary>>
      data = data <> <<"data", size::little-32>> <> @pcm
      assert {:ok, %{pcm: @pcm}} = Wav.parse(data)
    end
  end

  test "drops a trailing half sample" do
    {"fmt ", fmt_body} = fmt()
    data = <<"RIFF", 0::32, "WAVE", "fmt ", 16::little-32, fmt_body::binary>>
    data = data <> <<"data", 0::little-32>> <> @pcm <> <<9>>
    assert {:ok, %{pcm: @pcm}} = Wav.parse(data)
  end

  test "accepts WAVE_FORMAT_EXTENSIBLE with a PCM subformat" do
    {"fmt ", base} = fmt(format: 0xFFFE)
    # cbSize, valid bits, channel mask, then the SubFormat GUID (PCM = 1).
    ext = <<22::little-16, 16::little-16, 4::little-32, 1::little-16, 0::size(14 * 8)>>
    assert {:ok, %{pcm: @pcm}} = Wav.parse(wav([{"fmt ", base <> ext}, {"data", @pcm}]))
  end

  test "rejects stereo, 8-bit, and non-PCM audio with the format it found" do
    for {opts, key, value} <- [
          {[channels: 2], :channels, 2},
          {[bits: 8], :bits_per_sample, 8},
          {[format: 3], :audio_format, 3}
        ] do
      assert {:error, {:unsupported_format, %{^key => ^value}}} =
               Wav.parse(wav([fmt(opts), {"data", @pcm}]))
    end
  end

  test "rejects non-WAV data" do
    assert {:error, :not_wav} = Wav.parse("ID3 this is an mp3")
    assert {:error, :not_wav} = Wav.parse("")
  end

  test "rejects files missing the fmt or data chunk" do
    assert {:error, :missing_fmt_chunk} = Wav.parse(wav([{"data", @pcm}]))
    assert {:error, :missing_data_chunk} = Wav.parse(wav([fmt()]))
    assert {:error, :missing_fmt_chunk} = Wav.parse(wav([]))
  end

  test "read/1 returns file errors" do
    assert {:error, :enoent} = Wav.read("test/fixtures/does-not-exist.wav")
  end

  test "reads the committed fixture" do
    assert {:ok, %{sample_rate: 16_000, pcm: pcm}} = Wav.read(@fixture)
    # 28 s of 16 kHz 16-bit audio.
    assert_in_delta byte_size(pcm) / 32_000, 28.0, 0.5
  end
end
