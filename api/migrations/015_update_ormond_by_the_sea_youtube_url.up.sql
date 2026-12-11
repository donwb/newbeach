-- The Ormond-By-The-Sea YouTube live broadcast was replaced (the old video
-- ended and reads post_live, "recording is not available", since 2026-12-11),
-- so its watch URL rotated. Same pattern as 005 and 013: the restreamer
-- re-resolves from the new youtube_url at its next roster refresh or kickstart.
UPDATE cameras SET youtube_url = 'https://www.youtube.com/watch?v=P3UsFFhbko0', updated_at = NOW()
    WHERE id = 'ormond-by-the-sea';
