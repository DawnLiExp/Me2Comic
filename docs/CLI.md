# Me2Comic command line

The Me2Comic scheme embeds `me2comic-cli` and `Me2ComicWorker` in the app. Keep the bundle together. The CLI uses the GUI's saved parameters, scheduler and image engine without opening a window.

```sh
cli="/Applications/Me2Comic.app/Contents/MacOS/me2comic-cli"
"$cli" --help
"$cli" --version
"$cli" settings
"$cli" process --request request.json
```

Use `-h`, `--help` or no arguments to show the command list.

## Run one or more books

Each job takes a directory containing JPG, JPEG, PNG, WebP or BMP files directly inside it. The output is a parent directory. For example, input `/books/Vol.01` and output `/processed` produce JPEGs in `/processed/Vol.01/`. Images at or above the split threshold are saved right page first (`-1.jpg`), then left (`-2.jpg`).

The `outputs` list keeps both halves together in reading order. If a single page would take either half's name, the spread keeps its pair and the single page takes the first available number from `-3` onward. For example, a spread named `001.png` and a single page named `001-2.jpg` produce `001-1.jpg`, `001-2.jpg`, and `001-3.jpg`.

This example uses `jq` to build the request from the current settings. Substitute your paths. Give one input for a single book or list multiple inputs after the output path.

```sh
cli="/Applications/Me2Comic.app/Contents/MacOS/me2comic-cli"
"$cli" settings | jq -e --args '
  {settings: ., jobs: ($ARGS.positional[1:] | to_entries | map({
    id: ("book-" + (.key + 1 | tostring)), input: .value, output: $ARGS.positional[0]
  }))}
' "/processed" "/books/Vol.01" "/books/Vol.02" > request.json &&
"$cli" process --request request.json
```

## JSON request

`settings` prints the effective parameters and the saved output path, or an empty path if unset. It leaves preferences unchanged. Submit that snapshot under `settings`. The command reads each job's `output` even when the snapshot contains an `outputDirectory`. Editing the snapshot affects only that run.

```json
{
  "settings": {
    "outputDirectory": "/processed",
    "parameters": {
      "widthThreshold": 3000,
      "resizeHeight": 1648,
      "quality": 92,
      "threadCount": 0,
      "batchSize": 40,
      "unsharpRadius": 0,
      "unsharpSigma": 0,
      "unsharpAmount": 0,
      "unsharpThreshold": 0,
      "useGrayColorspace": true
    }
  },
  "jobs": [
    {"id": "B001", "input": "/books/Vol.01", "output": "/processed"},
    {"id": "B002", "input": "/books/Vol.02", "output": "/processed"}
  ]
}
```

Use unique job IDs. Each destination folder must be distinct from every other destination and every input folder. Me2Comic checks these paths before starting the batch. A rerun replaces matching JPEGs only after a successful conversion and leaves unrelated files alone.

- `threadCount: 0` selects automatic concurrency and batch size. To limit concurrency, use a positive value up to the physical core count and set `batchSize` between 1 and 1000. Books with the same output parent share workers.
- `widthThreshold` and `resizeHeight` are positive pixel values. After splitting, each page is scaled to exactly `resizeHeight` pixels tall, including smaller pages. The width is rounded to the nearest pixel, with a minimum of one pixel.
- JPEG quality ranges from 1 to 100. Set `unsharpAmount` to 0 to disable sharpening.
- `--version` includes the app version, localized painter build name and protocol version. Version, settings and help queries do not start an image worker.

## Results and cancellation

Read stdout as one JSON object per line. Diagnostics go to stderr. The CLI emits `job_started`, then `job_result` for each started job. The last event is a `summary` with results in request order. Invalid requests and missing components produce an `error` event.

```json
{"event":"job_started","id":"B001","stage":"processing"}
{"event":"job_result","id":"B001","result":{"id":"B001","status":"succeeded","outputs":["/processed/Vol.01/01.jpg"]}}
{"event":"summary","results":[{"id":"B001","status":"succeeded","outputs":["/processed/Vol.01/01.jpg"]}]}
```

Each result has a status of `succeeded`, `failed` or `cancelled`. The `outputs` array lists files written by this run, including successful replacements. A partial result can contain both files and an `error`. Send SIGINT or SIGTERM to stop. The CLI waits for its workers to exit and lists completed outputs. To retry, submit the unfinished jobs with the same settings snapshot.

An unreadable book folder returns `failed` with its path and the read error. A readable folder without supported images reports that no images were found. Other books continue in both cases.

If GraphicsMagick reports a corrupt JPEG, the CLI skips the entire source image and reports a read failure, even if the decoder produced pixels. A missing JPEG end marker can trigger this warning. Existing output files for that image stay untouched, including both halves of a spread. Other images continue processing.

Use `status` to detect cancellation. An intentional stop alone does not add an `error` field. Worker communication errors include the original reason, followed by any diagnostic output and nonzero exit status.

After launching a worker, Me2Comic waits up to 15 seconds for its initial response. A timeout stops the affected processing group and the CLI returns 1. This limit does not apply to image conversion.

| Exit code | Meaning |
| --- | --- |
| 0 | Successful query or all jobs succeeded |
| 1 | Image processing or worker startup failed |
| 2 | Invalid command, request or settings |
| 130 | Processing cancelled |
