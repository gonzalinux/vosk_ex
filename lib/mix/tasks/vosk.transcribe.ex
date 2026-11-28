defmodule Mix.Tasks.Vosk.Transcribe do
  @moduledoc """
  Transcribes a WAV audio file to text using Vosk speech recognition.

  The input must be a 16-bit mono PCM WAV file. Its sample rate must be at least
  the model's (16 kHz for most models): Vosk downsamples higher rates but can't
  upsample. To convert other audio:

      ffmpeg -i input.mp3 -ar 16000 -ac 1 -c:a pcm_s16le input_16k.wav

  ## Usage

      mix vosk.transcribe -i input.wav
      mix vosk.transcribe -i input.wav -o transcript.txt
      mix vosk.transcribe -i input.wav -o transcript.txt -m models/vosk-model-small-en-us-0.15

  ## Options

    * `-i`, `--input`  - Input WAV file (required). Must be 16-bit mono PCM.
    * `-o`, `--output` - Output text file. Prints to stdout if not specified.
    * `-m`, `--model`  - Path to Vosk model directory. Defaults to the `MODEL_PATH`
                         environment variable, or `models/vosk-model-small-en-us-0.15`.

  """

  use Mix.Task

  @shortdoc "Transcribes a WAV audio file to text"

  @requirements ["app.config"]

  @fallback_model "models/vosk-model-small-en-us-0.15"
  @convert_hint "ffmpeg -i <input> -ar 16000 -ac 1 -c:a pcm_s16le output_16k.wav"

  @impl Mix.Task
  def run(args) do
    {opts, _, _} =
      OptionParser.parse(args,
        strict: [input: :string, output: :string, model: :string],
        aliases: [i: :input, o: :output, m: :model]
      )

    input =
      opts[:input] ||
        Mix.raise("""
        Missing required option: -i <input.wav>

        Usage: mix vosk.transcribe -i file.wav [-o output.txt] [-m model/path]
        """)

    output = opts[:output]
    model_path = opts[:model] || System.get_env("MODEL_PATH") || @fallback_model

    unless File.dir?(model_path) do
      Mix.raise("Model not found at: #{model_path}\nRun: mix vosk.download_model")
    end

    wav =
      case VoskEx.Wav.read(input) do
        {:ok, wav} -> wav
        {:error, reason} -> Mix.raise(describe_error(input, reason))
      end

    {:ok, _} = Application.ensure_all_started(:vosk_ex)
    VoskEx.set_log_level(-1)

    Mix.shell().info("Loading model: #{model_path}")

    model =
      case VoskEx.Model.load(model_path) do
        {:ok, model} -> model
        {:error, reason} -> Mix.raise("Failed to load model: #{inspect(reason)}")
      end

    {:ok, recognizer} = VoskEx.Recognizer.new(model, wav.sample_rate)

    Mix.shell().info("Transcribing: #{input}")

    bytes_per_second = 2 * wav.sample_rate

    on_progress = fn done, total ->
      print_progress(div(done, bytes_per_second), div(total, bytes_per_second))
    end

    transcript =
      case VoskEx.Recognizer.transcribe(recognizer, wav.pcm, on_progress: on_progress) do
        {:ok, text} ->
          text

        {:error, :waveform_error} ->
          Mix.raise("""
          Transcription failed: Vosk rejected the audio.
          The file is #{wav.sample_rate} Hz; the model's rate is probably higher. Vosk can \
          downsample but not upsample. Convert it first:
            #{@convert_hint}\
          """)

        {:error, reason} ->
          Mix.raise("Transcription failed: #{inspect(reason)}")
      end

    IO.write("\r#{String.duplicate(" ", 50)}\r")

    if output do
      File.write!(output, transcript <> "\n")
      Mix.shell().info("Transcript written to: #{output}")
    else
      IO.puts(transcript)
    end
  end

  defp describe_error(input, :enoent), do: "Input file not found: #{input}"

  defp describe_error(input, {:unsupported_format, fmt}) do
    """
    #{input}: unsupported format (format=#{fmt.audio_format}, channels=#{fmt.channels}, \
    rate=#{fmt.sample_rate} Hz, bits=#{fmt.bits_per_sample}); expected 16-bit mono PCM
    Convert it first:
      #{@convert_hint}\
    """
  end

  defp describe_error(input, reason)
       when reason in [:not_wav, :missing_fmt_chunk, :missing_data_chunk] do
    "#{input}: not a valid WAV file (#{reason})\nConvert it first:\n  #{@convert_hint}"
  end

  defp describe_error(input, reason),
    do: "Could not read #{input}: #{:file.format_error(reason)}"

  defp print_progress(elapsed_s, total_s) when total_s > 0 do
    pct = min(100, round(elapsed_s * 100 / total_s))
    filled = div(pct, 5)
    bar = String.duplicate("█", filled) <> String.duplicate("░", 20 - filled)
    IO.write("\r  [#{bar}] #{pct}%  #{format_duration(elapsed_s)} / #{format_duration(total_s)}")
  end

  defp print_progress(_, _), do: :ok

  defp format_duration(seconds) do
    h = div(seconds, 3600)
    m = div(rem(seconds, 3600), 60)
    s = rem(seconds, 60)

    if h > 0 do
      :io_lib.format("~2..0B:~2..0B:~2..0B", [h, m, s]) |> List.to_string()
    else
      :io_lib.format("~2..0B:~2..0B", [m, s]) |> List.to_string()
    end
  end
end
