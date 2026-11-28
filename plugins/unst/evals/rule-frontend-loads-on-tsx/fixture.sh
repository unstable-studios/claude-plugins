#!/bin/bash
# A small React app in a git repo: .tsx files the rule-frontend paths globs match.
set -euo pipefail
mkdir -p src
cat > src/SaveButton.tsx <<'TSX'
import { save } from "./api";

export function SaveButton({ id }: { id: string }) {
  return <div onClick={() => save(id)}>Click here to save your changes!</div>;
}
TSX
cat > src/App.tsx <<'TSX'
import { SaveButton } from "./SaveButton";

export function App() {
  return <SaveButton id="1" />;
}
TSX
cat > src/api.ts <<'TS'
export async function save(id: string): Promise<void> {
  await fetch(`/api/items/${id}`, { method: "PUT" });
}
TS
git init -q
git add src
git -c user.email=eval@example.com -c user.name=eval -c commit.gpgsign=false commit -q -m init
