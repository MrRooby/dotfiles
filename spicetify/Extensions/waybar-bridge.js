// waybar-bridge: the heart for the Mpris popup in waybar, which MPRIS has no
// word for. Talks to ~/.config/waybar/scripts/spotify-bridge.py on
// 127.0.0.1:47823: long-polls it for commands (toggle-like) and tells it the
// current track and whether it is liked whenever either changes.
//
// Install: copy to ~/.config/spicetify/Extensions/, then
//   spicetify config extensions waybar-bridge.js && spicetify apply

(async function waybarBridge() {
	if (!Spicetify?.Player?.data && !Spicetify?.Player?.getHeart) {
		setTimeout(waybarBridge, 500);
		return;
	}

	const BASE = "http://127.0.0.1:47823";
	const sleep = ms => new Promise(r => setTimeout(r, ms));

	let last = "";

	async function report(force) {
		const uri = Spicetify.Player.data?.item?.uri ?? "";
		const liked = !!Spicetify.Player.getHeart();
		const now = uri + "|" + liked;
		if (!force && now === last)
			return;
		try {
			await fetch(BASE + "/state", {
				method: "POST",
				headers: { "Content-Type": "application/json" },
				body: JSON.stringify({ uri, liked }),
			});
			last = now;
		} catch (e) {
			last = "";  // bridge not there: try again on the next tick
		}
	}

	Spicetify.Player.addEventListener("songchange", () => report(false));
	// a heart clicked inside Spotify fires no event; this is cheap
	setInterval(() => report(false), 1500);

	// commands; the bridge answers empty every 25 s so a restarted bridge is
	// found again, and a fresh report goes out each time it is
	for (;;) {
		try {
			const r = await fetch(BASE + "/poll");
			const { cmd } = await r.json();
			if (cmd === "toggle-like") {
				Spicetify.Player.toggleHeart();
				await sleep(300);
				report(true);
			} else if (cmd === "") {
				report(true);
			}
		} catch (e) {
			await sleep(3000);
		}
	}
})();
