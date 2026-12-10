#!/bin/bash
# Resumable plain-curl download of Qwen3-TTS models (xet does not work on this network).
set -u
cd ~/tts-models
get() { # repo dir file sha
  mkdir -p "$2/$(dirname "$3")"
  for i in $(seq 1 50); do
    curl -sSL -C - --retry 5 -o "$2/$3" "https://huggingface.co/$1/resolve/main/$3" && break
    sleep 10
  done
  if [ -n "${4:-}" ]; then echo "$4  $2/$3" | sha256sum -c - || { echo "BAD $2/$3"; rm -f "$2/$3"; }; fi
}
for m in VoiceDesign Base; do
  [ -f Qwen3-TTS-1.7B-$m/.done ] && continue
  r=Qwen/Qwen3-TTS-12Hz-1.7B-$m; d=Qwen3-TTS-1.7B-$m
  for f in config.json generation_config.json merges.txt preprocessor_config.json tokenizer_config.json vocab.json speech_tokenizer/config.json speech_tokenizer/configuration.json speech_tokenizer/preprocessor_config.json; do get $r $d $f; done
  if [ $m = Base ] && [ -f Qwen3-TTS-1.7B-VoiceDesign/speech_tokenizer/model.safetensors ]; then cp Qwen3-TTS-1.7B-VoiceDesign/speech_tokenizer/model.safetensors $d/speech_tokenizer/; else get $r $d speech_tokenizer/model.safetensors 836b7b357f5ea43e889936a3709af68dfe3751881acefe4ecf0dbd30ba571258; fi
  [ $m = VoiceDesign ] && sha=391e8db219f292c515297cdceeb43e4eae67cdde35fa57e79a6a8a532fca0522 || sha=38fc7fc51c5e776e840414b6fd443962e9411b9654888fd7913e4da643cb857c
  get $r $d model.safetensors $sha
  [ -f $d/model.safetensors ] && touch $d/.done   # tts-server.py waits for this
  echo "DONE $m $(date)"
done
