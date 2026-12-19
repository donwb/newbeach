package predict

import (
	"hash/fnv"
	"strings"
	"time"
)

// The voice layer: the quiet lines — the surf read and an all-open city
// verdict — rotate through small pools so a board watched every day does not
// say "Pretty much flat out there" five days running. Variation is
// deterministic: the pick is seeded by the Eastern date and the daypart, so
// every device shows the same phrase, nothing flips between 10-minute
// refreshes (the tvOS verdict bar flashes on headline change, and that flash
// must mean news), and the wording changes at most three times a day.
//
// Closure copy never rotates. "Closed", "possible around 2:30pm", reopen
// labels and the rip current relay are factual states with fenced wording.

// Daypart boundaries, Eastern: morning until 11, midday until 4, evening after.
const (
	daypartMorning = "morning"
	daypartMidday  = "midday"
	daypartEvening = "evening"
)

func daypartOf(now time.Time) string {
	switch h := now.In(eastern).Hour(); {
	case h < 11:
		return daypartMorning
	case h < 16:
		return daypartMidday
	default:
		return daypartEvening
	}
}

// voiceSeed is the stable key for one (day, daypart, salt) — the salt keeps
// the surf line and the verdict from always landing on the same index.
func voiceSeed(now time.Time, salt string) uint32 {
	et := now.In(eastern)
	h := fnv.New32a()
	h.Write([]byte(et.Format("2006-01-02")))
	h.Write([]byte("|" + daypartOf(now) + "|" + salt))
	return h.Sum32()
}

// pickVariant chooses one phrase from pool for this daypart. Empty pool → "".
func pickVariant(now time.Time, salt string, pool []string) string {
	if len(pool) == 0 {
		return ""
	}
	return pool[int(voiceSeed(now, salt)%uint32(len(pool)))]
}

// fillHeight substitutes the surfer-terms height label: {h} as written,
// {H} capitalized for sentence starts.
func fillHeight(s, heightLabel string) string {
	s = strings.ReplaceAll(s, "{h}", heightLabel)
	return strings.ReplaceAll(s, "{H}", capFirst(heightLabel))
}

// Salty uses five-line pools. Step through them by Eastern calendar day
// and daypart so even someone checking every Saturday morning gets all
// five before a repeat. Use UTC for calendar arithmetic across DST.
func saltyLine(now time.Time, key string, pool []string) string {
	if len(pool) == 0 {
		return ""
	}
	y, m, d := now.In(eastern).Date()
	day := time.Date(y, m, d, 0, 0, 0, 0, time.UTC).Unix() / 86400
	part := map[string]int64{daypartMorning: 0, daypartMidday: 1, daypartEvening: 2}[daypartOf(now)]
	h := fnv.New32a()
	h.Write([]byte(key))
	offset := int64(h.Sum32())
	return pool[(day*3+part+offset)%int64(len(pool))]
}

// Use height-specific jokes only when the read supports them. A choppy
// knee-high day still gets the chop line, never the clean knee-high one.
var surfPools = map[string][]string{
	SurfFlat: {
		"Flat. Hope you kept the shortboard receipt.",
		"Lake Atlantic at the Inlet today.",
		"Flat as glass. More sharks than sets.",
		"Flat. Bigger waves in the Publix parking lot.",
		"Flat. Even the groms slept in.",
	},
	SurfBlown: {
		"Blown out. Great day to organize the garage.",
		"Blown out. The Inlet's a washing machine.",
		"Blown out. Might as well fix that ding.",
		"Blown out. Finally, a use for that kite.",
		"Blown out. Your boss gets you back today.",
	},
	SurfTextured: {
		"{H}, a little texture. Wax it anyway.",
		"{H} with texture. Orlando's en route.",
		"{H}, lightly ruffled. Still Volusia.",
		"{H} with texture. Pack the fish.",
		"{H}, some texture. Beacon after?",
	},
	SurfChoppy: {
		"{H} chop. Technically, those are waves.",
		"{H} slop. The groms will still go.",
		"{H} chop. Breakfast at the Beacon?",
		"{H} chop. A solid two out of ten.",
		"{H} chop. Not worth the Beachway line.",
	},
	SurfChoppy + ":nolabel": {
		"Choppy. Technically, those are waves.",
		"Chop. The Atlantic's on spin cycle.",
		"All chop, no rhythm.",
		"Choppy. Somebody wake me when it cleans up.",
		"Choppy. Even the pelicans look annoyed.",
	},
	SurfCleanSmall + ":knee-high": {
		"{H}. Bring the log. Leave the ego.",
		"{H}. Today we measure from the front.",
		"{H}. Great if you're three feet tall.",
		"{H}. That's why we sell nine-footers.",
		"{H}. The groms are calling it overhead.",
	},
	SurfCleanSmall + ":waist-high": {
		"{H}. Fun if you know what you're doing.",
		"{H}. Two turns if you're quick.",
		"{H}. Quit shopping for a new board.",
		"{H}. Enough to make you late for work.",
		"{H}. Your fish finally has plans.",
	},
	SurfCleanSmall: {
		"{H}. Depends how picky you are.",
		"{H}. Worth a look over the dunes.",
		"{H}. Better than folding T-shirts.",
		"{H}. I've paddled out for worse.",
		"{H}. Let's see what you brought.",
	},
	SurfCleanSmall + ":nolabel": {
		"Small and clean. Longboard department's open.",
		"Tiny and tidy. Bring some foam.",
		"Little peelers. Big opinions in the lot.",
		"Small and clean. Wax the log.",
		"Ankle slappers. Mind the ankles.",
	},
	SurfGood: {
		"{H} and clean. You still here?",
		"Clean {h}. Fine, I'll cover your shift.",
		"{H} and clean at the Inlet. Call in sick.",
		"Clean {h}. That's a pretty good excuse.",
		"{H} and clean. Even I'd paddle out.",
	},
	SurfFiring: {
		"{H} and firing. Suddenly everybody surfs.",
		"Clean {h}. Half of Orlando called in sick.",
		"{H} and firing. Shop opens whenever.",
		"Clean {h}. The Inlet's got a guest list.",
		"{H} and firing. Yes, I locked the shop.",
	},
}

// Quiet verdict headline pools for an all-open city with several ramps.
// {n} is the count word ("five"), {N} its capitalized form.
var allOpenHeadlines = []string{
	"All {n} open",
	"{N} for {n}",
	"Every ramp open",
	"Wide open — all {n}",
	"Nothing shut today",
	"All {n} ramps, all open",
}

// Quiet verdict detail lead-ins, followed by the driving-hours clause.
var noTideTroubleLeads = []string{
	"No tide trouble expected",
	"Tide's no threat today",
	"Nothing in the tide to worry about",
	"Easy tide day",
	"The tide's staying out of the way",
}

// allOpenHeadline is the rotating all-open headline for a city; single-ramp
// cities keep the fixed line.
func allOpenHeadline(now time.Time, rampCount int) string {
	if rampCount == 1 {
		return "The ramp is open"
	}
	n := countWord(rampCount)
	s := pickVariant(now, "verdict", allOpenHeadlines)
	s = strings.ReplaceAll(s, "{n}", n)
	return strings.ReplaceAll(s, "{N}", capFirst(n))
}
