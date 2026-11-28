defmodule VoskEx.BenchmarkTest do
  use ExUnit.Case

  # Benchmark is excluded by default (see test_helper.exs). Run with:
  #
  #     mix test --only benchmark
  #
  # Change @audio_file to benchmark a different 16 kHz mono PCM WAV file.
  @audio_file "test/fixtures/127389__acclivity__thetimehascome.wav"

  @moduletag timeout: :infinity
  @model_path System.get_env("MODEL_PATH") || "models/vosk-model-small-en-us-0.15"
  @chunk_size 4000
  @output_file "BENCHMARKS.md"

  @tag :integration
  @tag :benchmark
  test "benchmark transcription" do
    if not File.dir?(@model_path) do
      IO.puts("\nSkipping benchmark - model not found at #{@model_path}")
      IO.puts("Run: mix vosk.download_model")
    else
      VoskEx.set_log_level(-1)

      {model_load_us, {:ok, model}} =
        :timer.tc(fn -> VoskEx.Model.load(@model_path) end)

      model_load_ms = div(model_load_us, 1000)

      results = [benchmark_file(model, Path.basename(@audio_file), @audio_file)]

      write_report(results, model_load_ms)

      IO.puts("\n=== VoskEx Benchmark Results ===")
      IO.puts("Model load time: #{model_load_ms} ms (one-time cost)\n")

      IO.puts(
        String.pad_trailing("File", 55) <>
          String.pad_leading("Duration", 10) <>
          String.pad_leading("Time", 10) <>
          String.pad_leading("RTF", 8)
      )

      IO.puts(String.duplicate("-", 83))

      for r <- results do
        IO.puts(
          String.pad_trailing(r.filename, 55) <>
            String.pad_leading("#{Float.round(r.audio_duration_s, 1)}s", 10) <>
            String.pad_leading("#{r.transcription_ms}ms", 10) <>
            String.pad_leading("#{Float.round(r.rtf, 3)}x", 8)
        )
      end

      IO.puts("\nReport written to #{@output_file}")

      assert [%{transcript: transcript}] = results
      assert transcript != ""
    end
  end

  defp benchmark_file(model, filename, path) do
    {:ok, wav} = VoskEx.Wav.read(path)
    audio_duration_s = byte_size(wav.pcm) / (2 * wav.sample_rate)

    {:ok, recognizer} = VoskEx.Recognizer.new(model, wav.sample_rate)

    {transcription_us, {:ok, transcript}} =
      :timer.tc(fn ->
        VoskEx.Recognizer.transcribe(recognizer, wav.pcm, chunk_size: @chunk_size)
      end)

    %{
      filename: filename,
      audio_duration_s: audio_duration_s,
      transcription_ms: div(transcription_us, 1000),
      rtf: transcription_us / 1_000_000 / audio_duration_s,
      transcript: transcript
    }
  end

  defp write_report(results, model_load_ms) do
    model_name = Path.basename(@model_path)
    date = Date.utc_today() |> Date.to_string()
    os_info = :os.cmd(~c"uname -srm") |> List.to_string() |> String.trim()

    table_rows =
      results
      |> Enum.map(fn r ->
        "| `#{r.filename}` | #{Float.round(r.audio_duration_s, 1)}s | #{r.transcription_ms} ms | #{Float.round(r.rtf, 3)}x |"
      end)
      |> Enum.join("\n")

    transcript_blocks =
      results
      |> Enum.map(fn r ->
        """
        ### `#{r.filename}`
        > #{if r.transcript == "", do: "_(no speech detected)_", else: r.transcript}
        """
      end)
      |> Enum.join("\n")

    content = """
    # VoskEx Benchmarks

    **Generated:** #{date}
    **Model:** `#{model_name}`
    **Model load time:** #{model_load_ms} ms _(one-time cost, not included in RTF)_
    **Audio:** 16-bit mono PCM WAV, read with `VoskEx.Wav`
    **Chunk size:** #{@chunk_size} bytes _(streaming simulation)_
    **Platform:** #{os_info}

    ## Results

    | File | Duration | Transcription Time | RTF |
    |------|----------|--------------------|-----|
    #{table_rows}

    **RTF** (Real-Time Factor) = transcription time / audio duration. Values `< 1.0` mean faster than real-time.

    ## Transcripts

    #{transcript_blocks}
    ## Notes

    - Audio converted using: `ffmpeg -ar 16000 -ac 1 -c:a pcm_s16le`
    - Default sample: "The Time Has Come" by [acclivity](https://freesound.org/people/acclivity/) on [freesound.org](https://freesound.org), under a Creative Commons license.
    """

    File.write!(@output_file, content)
  end
end
