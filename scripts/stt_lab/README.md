# ElevenLabs streaming check on the experiment branch

This check uses the SynTrace replay router and Scribe v3 Live adapter with multilingual mode, 16 kHz mono PCM and manual commit. It exercises the WebSocket path at speech speed with a simulated transcript destination. It does not contact the meeting server, change an environment file or deploy an image. A microphone test with LiveKit is a separate step.

## Before a live run

* Use the GitHub Environment named `stt-lab`. Select only the exact branch `feature/stt-provider-lab` for deployments and configure a required reviewer. Only approve the reviewed revision. Keep the credential out of repository secrets.
* Set the environment secret `ELEVENLABS_API_KEY` to a fresh, short-lived, Speech to Text only key. Set a low credit cap. Disable any key previously shared in chat. Keep paid usage and top-ups off.
* Check remaining **free** realtime quota in the provider dashboard. The key needs no billing or subscription permission. The workflow cannot check that balance. Allow for two streams of 34.007 seconds each, minimum billing increments and overhead. Do not approve if any payment is possible.
* Use the lab workflow on this branch only. Regular pushes use loopback exclusively. A live request requires a new push by the repository owner with the exact approval subject defined in the workflow, the first run attempt and the protected environment. Rerunning a job never requests another cloud session. Inspect the workflow's checkout SHA and code before approving. Disable the temporary key after testing.

## Interpreting results

The public log reports numeric scores and status. No audio, secret, raw message or transcript is published as an artifact. If either fixture differs from the expected WAV, execution stops before streaming. If the first session fails, the second is skipped. There is no provider retry or fallback in this test.

* `firstPartialMs` measures from the first audio send to the first nonempty partial, excluding connection setup. A missing partial yields null.
* `finalP50Ms` and `finalP95Ms` are the replay router's approximate receipt delays from manual segment boundaries. These include buffering and scheduling. Small segment counts make percentiles noisy.
* `technicalTerms` counts 12 distinct technical spellings, accepting “log out” as “logout”. `englishMarkers` counts six words from the English-only sentence. `arabicPresent` checks for Arabic script. These checks do not measure word error rate or speaker attribution.
* `complete` requires a provider session, drained stream, full audio submission, at least one nonempty final and no provider failures. It cannot detect every omission.

## Reproduce without any credentials

Use CPython 3.12 on Linux x86-64 in a fresh virtual environment with curl available. Run from the repository root. The directory must be new. Files are created exclusively.

```bash
python -I -m pip install --only-binary=:all: --require-hashes -r scripts/stt_lab/requirements.txt
fixture_dir="$(mktemp -d)"
python -I scripts/stt_lab/samples.py "$fixture_dir"
python -I scripts/stt_lab/guard_checks.py "$fixture_dir"
python -I scripts/stt_lab/probe.py "$fixture_dir"
```

The builder downloads verified public inputs. The default probe sends audio only to an in-process loopback server, which returns synthetic messages. It checks each PCM byte received.

## Public speech sources

Five excerpts are resampled and concatenated with half-second gaps. The second version raises only the English excerpt by 7 dB. Both complete WAV hashes are fixed in `samples.py`.

* [EGYSpeak](https://huggingface.co/datasets/MohamedGomaa30/EGYSpeak) by MohamedGomaa30, derived from fadisarwat/egyptian-arabic-lines, 001IWH_1218.wav, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
* [LibriSpeech](https://www.openslr.org/12/) by Vassil Panayotov, Guoguo Chen, Daniel Povey and Sanjeev Khudanpur, 2015, 1272-128104-0006 via [hf-internal-testing](https://huggingface.co/datasets/hf-internal-testing/librispeech_asr_dummy), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).
* [Perle AI ASR Code Switch](https://huggingface.co/datasets/Perle-ai/ASR_Code_Switch), Egyptian Arabic and English, MIT license. Clip identifiers are listed in `samples.py`.

## Access diagnostics

A separate owner push using the exact access-check message in the workflow checks whether the free tier is visible and reads at most the first Scribe WebSocket event. It never sends audio. A Speech to Text only key may have no subscription read access. Keep that restriction in place. The diagnostic prints fixed categories only. Its trigger and the two-clip trigger are mutually exclusive.

## Bounded session mode

The live CI step requests one [single-use Scribe token](https://elevenlabs.io/docs/api-reference/tokens/create) per fixture with a 55-second session limit. It waits for the server to confirm the session before sending audio. It never forwards the long-lived credential on the WebSocket, follows no redirects and does not retry a rejected session. A new owner push with the exact approval message in the reviewed workflow is required. Local replay and ordinary pushes still use loopback by default.

## Fixture diagnostics

The loopback requires exactly five manual commits per public fixture, including when final acknowledgement arrives after end of input. A zero-only tail after the final commit adds no new request. All audio bytes still travel to the adapter.

Live output adds a fixed 12-bit hit list in the order of TERMS in probe.py, ten Egyptian Arabic markers from the opening and a contiguous match for the English sentence after normalizing punctuation, case and Mr./Mister. Marker counts apply across the full transcript. None of these values is a general accuracy estimate.
