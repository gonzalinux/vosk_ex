defmodule VoskEx.Wav do
  @moduledoc """
  Minimal WAV (RIFF) reader that extracts the PCM samples Vosk needs.

  Don't assume a fixed 44-byte header: most tools, ffmpeg included, add extra
  chunks such as `LIST` before the audio data. If you skip 44 bytes anyway,
  the leftover header bytes go to the recognizer as if they were audio. This
  module walks the RIFF chunks, finds the format and data chunks, and checks
  that the audio is something Vosk accepts: 16-bit PCM, mono.

  Any sample rate is accepted, because the rate a recognizer can take depends on
  the model. Create the recognizer with the file's rate: Vosk can downsample to the
  model's rate (for example 44.1 kHz audio with a 16 kHz model) but can't
  upsample, so audio below the model's rate makes `accept_waveform/2` return
  `:error`.

      {:ok, wav} = VoskEx.Wav.read("audio.wav")
      {:ok, recognizer} = VoskEx.Recognizer.new(model, wav.sample_rate)
      {:ok, text} = VoskEx.Recognizer.transcribe(recognizer, wav.pcm)

  To convert other audio to a supported WAV file:

      ffmpeg -i input.mp3 -ar 16000 -ac 1 -c:a pcm_s16le output.wav
  """

  @type t :: %{pcm: binary(), sample_rate: pos_integer(), channels: 1, bits_per_sample: 16}

  @type format :: %{
          audio_format: non_neg_integer(),
          channels: non_neg_integer(),
          sample_rate: non_neg_integer(),
          bits_per_sample: non_neg_integer()
        }

  @type error ::
          :not_wav
          | :missing_fmt_chunk
          | :missing_data_chunk
          | {:unsupported_format, format()}
          | File.posix()

  @pcm 1
  @extensible 0xFFFE

  @doc """
  Reads a WAV file and returns its PCM data and sample rate.

  ## Errors

  - `:not_wav`: the file doesn't start with a `RIFF`/`WAVE` header
  - `:missing_fmt_chunk` / `:missing_data_chunk`: the file is truncated or malformed
  - `{:unsupported_format, format}`: not 16-bit mono PCM; `format` describes what was found
  - a `File.posix()` reason such as `:enoent` when the file can't be read
  """
  @spec read(Path.t()) :: {:ok, t()} | {:error, error()}
  def read(path) do
    with {:ok, data} <- File.read(path), do: parse(data)
  end

  @doc """
  Parses WAV data that is already in memory, such as an upload. See `read/1`.
  """
  @spec parse(binary()) :: {:ok, t()} | {:error, error()}
  def parse(<<"RIFF", _size::little-32, "WAVE", chunks::binary>>), do: parse_chunks(chunks, nil)
  def parse(data) when is_binary(data), do: {:error, :not_wav}

  defp parse_chunks(<<"fmt ", size::little-32, body::binary-size(size), rest::binary>>, _fmt)
       when size >= 16 do
    <<audio_format::little-16, channels::little-16, sample_rate::little-32, _byte_rate::little-32,
      _block_align::little-16, bits::little-16, ext::binary>> = body

    fmt = %{
      audio_format: effective_format(audio_format, ext),
      channels: channels,
      sample_rate: sample_rate,
      bits_per_sample: bits
    }

    parse_chunks(skip_pad(rest, size), fmt)
  end

  defp parse_chunks(<<"data", _size::little-32, _::binary>>, nil),
    do: {:error, :missing_fmt_chunk}

  defp parse_chunks(<<"data", size::little-32, rest::binary>>, fmt) do
    with :ok <- validate(fmt) do
      # Streaming writers may leave the size as 0 or 0xFFFFFFFF; use what's there.
      size = if size == 0 or size > byte_size(rest), do: byte_size(rest), else: size
      # Drop a trailing half-sample so the data is always whole 16-bit samples.
      pcm = binary_part(rest, 0, size - rem(size, 2))
      {:ok, %{pcm: pcm, sample_rate: fmt.sample_rate, channels: 1, bits_per_sample: 16}}
    end
  end

  defp parse_chunks(<<_id::binary-4, size::little-32, _::binary-size(size), rest::binary>>, fmt) do
    parse_chunks(skip_pad(rest, size), fmt)
  end

  defp parse_chunks(_rest, nil), do: {:error, :missing_fmt_chunk}
  defp parse_chunks(_rest, _fmt), do: {:error, :missing_data_chunk}

  # WAVE_FORMAT_EXTENSIBLE stores the real format in the first two bytes of the
  # SubFormat GUID, which starts 8 bytes into the extension.
  defp effective_format(@extensible, <<_cb::16, _::binary-6, sub_format::little-16, _::binary>>),
    do: sub_format

  defp effective_format(audio_format, _ext), do: audio_format

  # RIFF chunks are word-aligned: an odd-sized chunk is followed by a pad byte.
  defp skip_pad(<<_pad, rest::binary>>, size) when rem(size, 2) == 1, do: rest
  defp skip_pad(rest, _size), do: rest

  defp validate(%{audio_format: @pcm, channels: 1, bits_per_sample: 16, sample_rate: rate})
       when rate > 0,
       do: :ok

  defp validate(fmt), do: {:error, {:unsupported_format, fmt}}
end
