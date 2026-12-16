package predict

import (
	"strings"
	"time"

	"github.com/donwb/beach/api/internal/models"
	"github.com/donwb/beach/api/internal/weather"
)

var greatWeekendLines = []string{
	"Both days look great. Mow Monday.",
	"Two great days. Better buy more ice.",
	"Both days look great. Hide the chore list.",
	"Great all weekend. Keep the chairs in the truck.",
	"Both days look great. Even Sunday.",
}

// Optional board asides. The verdict itself stays literal, including the
// reason, confidence and times. Keep each aside within 40 characters.
var boardPools = map[string][]string{
	"open": {
		"Wide open. Try not to get stuck.",
		"Grab the cooler. The good one.",
		"You packed the chairs this time, right?",
		"The tow truck guy likes optimists.",
		"Go on. The lawn can wait.",
	},
	"saturday": {
		"Orlando's on the way. Hurry up.",
		"I-4 just woke up.",
		"Orlando found its flip-flops.",
		"Beat the mouse ears to the sand.",
		"Somewhere on I-4, a cooler just tipped.",
	},
	"nsb": {
		"Beachway regulars know the drill.",
		"See you at Third. Bring ice.",
		"Crawford folks, your secret's safe.",
		"Flagler or Third? Choose wisely.",
		"See? Worth the wait at the bridge.",
	},
	"4X4 ONLY": {
		"4x4 only. Your rental Camry disagrees.",
		"4x4 only. Jeep stickers don't count.",
		"Four floor mats don't make a 4x4.",
		"4x4 only. A tow strap isn't a plan.",
		"4x4 only. Sport mode doesn't count.",
	},
	"CLOSED - AT CAPACITY": {
		"Full. Should've gotten up earlier.",
		"At capacity. Somebody hit snooze.",
		"Full. Everybody had your idea.",
		"Full. That second cup cost you.",
		"At capacity. Next time, eat in the car.",
	},
	turtleClearedStatus: {
		"Turtles. They were here first.",
		"Turtles outrank us. Fair enough.",
		"Turtle time. Locals with flippers first.",
		"Sea turtles. Original residents.",
		"Turtles get the right of way.",
	},
	tideClosedStatus: {
		"Ocean's using the beach right now.",
		"Atlantic called dibs.",
		"The tide brought its own parking pass.",
		"Hard to argue with an entire ocean.",
		"The Atlantic's got the good spot.",
	},
	"reopened": {
		"Alright, you're back in business.",
		"As you were, cooler crew.",
		"Go ahead. Uncancel the plans.",
		"Good thing you kept the ice.",
		"Now where'd you put the keys?",
	},
	"night": {
		"Go home. Or Flagler.",
		"Beach driving's done. Try Flagler.",
		"See you on the avenue.",
		"Flagler Ave gets the night shift.",
		"Time to trade Beachway for Flagler.",
	},
	"afterhours": {
		"Shake the sand out before you get in.",
		"Go home. Rinse the chairs.",
		"That's a wrap. Count the kids.",
		"Your floor mats are the beach now.",
		"See you tomorrow. Earlier this time.",
	},
	"cool": {
		"Locals in hoodies. Canadians swimming.",
		"Florida winter. Both sleeves out.",
		"Somebody check on the Floridians.",
		"Hoodies here. Beach day in Buffalo.",
		"The flip-flops stay on. Obviously.",
	},
	"hot": {
		"Feels like the inside of a bait bucket.",
		"The sand's set to broil.",
		"The steering wheel's a panini press.",
		"That seat belt buckle's got plans.",
		"Hope you brought ice for the ice.",
	},
	"storms": {
		"Thunderstorms. Florida's on schedule.",
		"Thunderstorms. Florida's matinee.",
		"Thunderstorms. Cue the wet Publix run.",
		"Thunderstorms. Afternoon shift's here.",
		"Thunderstorms. So much for dry towels.",
	},
	"perfect": {
		"Even I'm out of complaints.",
		"Fine. This one's postcard material.",
		"This is why we put up with August.",
		"Don't tell your friends up north.",
		"I take back what I said about Florida.",
	},
}

// Add the optional aside only to today's board. Never change risk, timing,
// the factual headline, or text returned by the prediction tools.
func addBoardAsides(out *Outlook, ramps []models.RampStatusWithSince, events map[string][]models.StatusEvent, cond *weather.Conditions) {
	now := out.GeneratedAt.In(eastern)
	for i := range out.Cities {
		cv := &out.Cities[i]
		key := boardVoiceKey(now, *cv, ramps, events, out.Ramps, cond)
		cv.Aside = saltyLine(now, key, boardPools[key])
	}
}

func boardVoiceKey(now time.Time, cv CityVerdict, ramps []models.RampStatusWithSince, events map[string][]models.StatusEvent, outlooks []RampOutlook, cond *weather.Conditions) string {
	nsb := cv.City == "NEW SMYRNA BEACH"
	var cause string
	reopened := false
	for _, r := range ramps {
		if r.City != cv.City {
			continue
		}
		if r.AccessStatus == "OPEN" {
			reopened = reopened || recentlyReopened(now, events[r.AccessID])
			continue
		}
		// A single joke can't explain a mix of restrictions.
		if cause != "" && cause != r.AccessStatus {
			return ""
		}
		cause = r.AccessStatus
	}

	// Leave the board to the forecast if any ramp could shut.
	for _, ro := range outlooks {
		if ro.City == cv.City && ro.Reason == ReasonHighTide && (ro.Risk == RiskPossible || ro.Risk == RiskLikely) {
			return ""
		}
	}
	sky := ""
	if cond != nil {
		sky = strings.ToLower(cond.Description)
	}
	if strings.Contains(sky, "thunder") {
		if now.Hour() >= 12 && now.Hour() < 18 && cv.State == CityStateAllOpen {
			return "storms"
		}
		return ""
	}
	switch cv.State {
	case CityStateOvernight:
		if cause == turtleClearedStatus {
			return cause
		}
		if now.Hour() < 16 {
			return ""
		}
		if nsb {
			return "night"
		}
		return "afterhours"
	case CityStateSomeClosed:
		switch cause {
		case "4X4 ONLY", "CLOSED - AT CAPACITY", turtleClearedStatus, tideClosedStatus:
			return cause
		}
		return ""
	case CityStateAllOpen:
		if reopened {
			return "reopened"
		}
		if now.Weekday() == time.Saturday && now.Hour() < 11 {
			return "saturday"
		}
		if cond != nil {
			switch {
			case cond.Temperature >= 60 && cond.Temperature < 70:
				return "cool"
			case cond.Temperature >= 93:
				return "hot"
			case cond.Temperature >= 74 && cond.Temperature <= 84 &&
				cond.WindSpeedMph != nil && *cond.WindSpeedMph < 12 &&
				(sky == "sunny" || sky == "clear" || sky == "fair" || sky == "mostly sunny"):
				return "perfect"
			}
		}
		if nsb && now.YearDay()%2 == 0 {
			return "nsb"
		}
		return "open"
	}
	return ""
}

// Reuse the prior's chronological history. A normal morning OPEN or a
// fresh poll of an already-open ramp is not a reopening.
func recentlyReopened(now time.Time, history []models.StatusEvent) bool {
	n := len(history)
	if n < 2 {
		return false
	}
	prev, last := history[n-2], history[n-1]
	if last.AccessStatus != "OPEN" || now.Before(last.RecordedAt) || now.Sub(last.RecordedAt) > 30*time.Minute {
		return false
	}
	return (prev.AccessStatus == tideClosedStatus || prev.AccessStatus == "CLOSED - AT CAPACITY") &&
		prev.RecordedAt.In(eastern).Format(time.DateOnly) == now.In(eastern).Format(time.DateOnly)
}
