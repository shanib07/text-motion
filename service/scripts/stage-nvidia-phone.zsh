set -eu
if [[ ! -t 0 ]]; then
  print -u2 'Run npm run setup:nvidia-phone in Terminal to enter the NVIDIA key privately.'
  exit 1
fi

read -rs "text_motion_nvidia_phone_key?Paste the NVIDIA API key, then press Return: "
print
printf '%s\n' "$text_motion_nvidia_phone_key" | node "${0:A:h}/nvidia-phone-key.mjs"
unset text_motion_nvidia_phone_key
