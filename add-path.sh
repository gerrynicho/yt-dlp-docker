#!/bin/bash
# Makes "dl" available in every terminal, by linking ~/.local/bin/dl to dl.sh in this repo.
# Safe to run more than once. Run it again if you move or rename the repo folder.
repo=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")
link="$HOME/.local/bin/dl"

if [[ -e $link && ! -L $link ]]; then
    echo "$link already exists and is not a link. Move it away first." >&2
    exit 1
fi
mkdir -p "$HOME/.local/bin" && chmod +x "$repo/dl.sh" && ln -sfn "$repo/dl.sh" "$link" || exit 1
echo "Linked $link -> $repo/dl.sh"

case ":$PATH:" in
    *":$HOME/.local/bin:"*) echo "You can use dl now." ;;
    *)
        echo "$HOME/.local/bin is not in your PATH yet. Add this line to ~/.bashrc (or your shell's"
        echo "own startup file), then open a new terminal:"
        echo '  export PATH="$HOME/.local/bin:$PATH"' ;;
esac
