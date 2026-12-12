set -eu

if [[ ! -t 0 ]]; then
  print -u2 'Run npm run setup:qwen in a Terminal window to enter the key privately.'
  exit 1
fi

cd -- "${0:A:h:h}"
umask 077
read -r 'text_motion_workspace?Enter your Singapore Model Studio workspace ID: '
if [[ ${#text_motion_workspace} -gt 63 ]] || ! [[ "$text_motion_workspace" =~ '^[a-z0-9]+(-[a-z0-9]+)*$' ]]; then
  print -u2 'Enter the workspace ID from the Model Studio console.'
  exit 1
fi

read -rs 'text_motion_key?Paste your Alibaba Model Studio API key, then press Return: '
print
if [[ "$text_motion_key" != sk-?* || "$text_motion_key" == *[^a-zA-Z0-9_-]* ]]; then
  print -u2 'Enter the Alibaba Model Studio API key beginning with sk-.'
  exit 1
fi

text_motion_key_file=$(mktemp .env.qwen.XXXXXX)
trap 'rm -f -- "$text_motion_key_file"' EXIT
printf 'DASHSCOPE_API_KEY=%s\nDASHSCOPE_WORKSPACE_ID=%s\n' "$text_motion_key" "$text_motion_workspace" > "$text_motion_key_file"
mv -f -- "$text_motion_key_file" .env.qwen
unset text_motion_key
print 'Key saved to service/.env.qwen. Start the live service with npm run start:studio.'
