// HongMix 3.0.1 Turn On Features: the feature ids (FeatureOn / FeatureOpen Value, "features" in /api/state).
export const FEATURES = [
	['audiomixer', 'Audio Mixer'], ['audioplayer', 'Audio Player'], ['audiomatrix', 'Audio Matrix'], ['avsync', 'A/V Sync Measurement'],
	['ptz', 'PTZ'], ['virtualptz', 'Virtual PTZ'], ['ccu', 'Camera Control'], ['colormatch', 'Camera Color Match'], ['replay', 'Replay'], ['clipstudio', 'Clip Studio'],
	['titledesk', 'H Title Desk'], ['rundown', 'Rundown'], ['datasources', 'Data Sources'], ['prompter', 'Teleprompter'],
	['talentcue', 'Talent Cue'], ['videocue', 'Video Cue'], ['scripts', 'Scripts'], ['telestrator', 'Telestrator'], ['macros', 'Macro Panel'], ['stingers', 'Stinger Settings'],
	['multilayouts', 'MultiLayouts'], ['me2', 'ME 2'], ['hyperdeck', 'HyperDeck'], ['videohub', 'Videohub'],
	['remoteguests', 'Remote Guests'], ['intercom', 'Intercom'], ['remotestudio', 'Remote Studio'], ['maclink', 'Mac Link'], ['auxmatrix', 'AUX Video Matrix'],
	['toolsmenu', 'Tools menu and ToolViewer'], ['toolviewer', 'ToolViewer'], ['scopes', 'Scopes'], ['multiview', 'MultiView'],
	['statistics', 'Statistics and Monitoring'], ['backstage', 'Backstage'], ['modules', 'Module columns (labs)'],
	['auplugins', 'Audio Unit plug-ins (labs)'], ['dlscheduled', 'DeckLink scheduled playback (labs)'],
	['dlhotplug', 'DeckLink reconnect recovery (labs)'], ['ndiuyvy', 'Receive NDI as UYVY (labs)'], ['framesync', 'Input frame sync (labs)'],
	['singlegpuwait', 'Single GPU wait (labs)'], ['ownclock', 'Own audio clock (labs)'], ['lipsynccapture', 'Capture input lip sync (labs)'],
	['adaptivejitter', 'NDI/SRT adaptive audio buffer (labs)'], ['chromiumoop', 'Chromium in a separate process (labs)'],
].map(([id, label]) => ({ id, label }))
