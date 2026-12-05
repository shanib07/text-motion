set -eu

if [[ "${1:-}" == opustokens ]]; then
  text_motion_setup=opustokens
  text_motion_env=.env.opustokens
  text_motion_variable=OPUSTOKENS_AUTH_TOKEN
  text_motion_label='OpusTokens gateway token'
  text_motion_prefix=sk-
elif [[ "${1:-}" == qwen ]]; then
  text_motion_setup=qwen
  text_motion_env=.env.qwen
  text_motion_variable=DASHSCOPE_API_KEY
  text_motion_label='Alibaba Model Studio API key'
  text_motion_prefix=sk-
else
  text_motion_setup=claude
  text_motion_env=.env.local
  text_motion_variable=ANTHROPIC_API_KEY
  text_motion_label='Claude API key'
  text_motion_prefix=sk-ant-
fi

if [[ ! -t 0 ]]; then
  print -u2 "Run npm run setup:$text_motion_setup in a Terminal window to enter the key privately."
  exit 1
fi

cd -- "${0:A:h:h}"
umask 077
if [[ "$text_motion_setup" == qwen ]]; then
  read -r "text_motion_workspace?Enter your Singapore Model Studio workspace ID: "
  if [[ -z "$text_motion_workspace" || "$text_motion_workspace" == *[^a-z0-9-]* ]]; then
    print -u2 'Enter the workspace ID from the Model Studio console.'
    exit 1
  fi
fi
read -rs "text_motion_key?Paste your $text_motion_label, then press Return: "
print

if [[ "$text_motion_key" != "$text_motion_prefix"?* || "$text_motion_key" == *[^a-zA-Z0-9_-]* ]]; then
  print -u2 "Enter the $text_motion_label beginning with $text_motion_prefix."
  exit 1
fi
if [[ "$text_motion_setup" == opustokens && "$text_motion_key" == sk-ant-* ]]; then
  print -u2 'Enter a token issued by OpusTokens. For a Claude Console key, use npm run setup:claude.'
  exit 1
fi

text_motion_key_file=$(mktemp "$text_motion_env.XXXXXX")
trap 'rm -f -- "$text_motion_key_file"' EXIT
printf '%s=%s\n' "$text_motion_variable" "$text_motion_key" > "$text_motion_key_file"
if [[ "$text_motion_setup" == qwen ]]; then
  printf 'DASHSCOPE_WORKSPACE_ID=%s\n' "$text_motion_workspace" >> "$text_motion_key_file"
fi
mv -f -- "$text_motion_key_file" "$text_motion_env"
unset text_motion_key
print "Key saved to service/$text_motion_env. Start the live service with npm run start:$text_motion_setup."
