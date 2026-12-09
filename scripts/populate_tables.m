

script_filepath = mfilename('fullpath');
repository_dir = fileparts(fileparts(script_filepath));
addpath(genpath(repository_dir));

connect_datajoint00

% Every step's failures are collected here and sent to Slack at the end
% (report_populate_errors), so one failing table no longer stops the rest or
% fails silently. Keys that failed are retried on the next run.
populate_errors = add_populate_failure();

try
    reset_reweight_subjects();
catch err
    populate_errors = add_populate_failure(populate_errors, 'reset_reweight_subjects', struct([]), err);
end

% Populate scheduling tables
try
    populate_schedule_for_tomorrow()
catch err
    populate_errors = add_populate_failure(populate_errors, 'populate_schedule_for_tomorrow', struct([]), err);
end
try
    populate_technician_schedule()
catch err
    populate_errors = add_populate_failure(populate_errors, 'populate_technician_schedule', struct([]), err);
end

try
    updateProtocolLevelTable;
    updateTrainingProfileProtocol;
catch err
    populate_errors = add_populate_failure(populate_errors, 'updateProtocolLevelTable/updateTrainingProfileProtocol', struct([]), err);
end

% Populate behavior tables
session_details_failures();  % forget any from an earlier run in this MATLAB
populate_errors = populate_and_collect_errors(populate_errors, 'acquisition.Session');
% Sessions inserted without all their follow-up records (water, manipulations,
% subtasks, video): those records aren't tried again, so they are reported.
[details_keys, details_errors] = session_details_failures();
populate_errors = add_populate_failure(populate_errors, ...
    'acquisition.Session follow-up records (not retried)', details_keys, details_errors);
populate_errors = populate_and_collect_errors(populate_errors, 'acquisition.SessionBlock');
populate_errors = populate_and_collect_errors(populate_errors, 'behavior.TowersSession');
populate_errors = populate_and_collect_errors(populate_errors, 'behavior.TowersBlock');
populate_errors = populate_and_collect_errors(populate_errors, 'behavior.SpatialTimeBlobs');


% Populate optogenetics tables
try
    sm = acquisition.SessionManipulation;
    ref_date = char(datetime(datetime('now') - days(14),'Format', 'uuuu-MM-dd'));
    query_sessions = ['session_date > "', ref_date, '"'];
    sm.ingest_previous_optogenetic_sessions(query_sessions);
catch err
    populate_errors = add_populate_failure(populate_errors, 'ingest_previous_optogenetic_sessions', struct([]), err);
end

populate_errors = populate_and_collect_errors(populate_errors, 'optogenetics.OptogeneticSession');

%Populate all corresponding subtasks tables
try
    ingest_subtasks()
catch err
    populate_errors = add_populate_failure(populate_errors, 'ingest_subtasks', struct([]), err);
end

% Populate pupillometry tables
populate_errors = populate_and_collect_errors(populate_errors, 'pupillometry.PupillometrySession');
populate_errors = populate_and_collect_errors(populate_errors, 'pupillometry.PupillometrySyncBehavior');

%Populate posture_tracking tables
populate_errors = populate_and_collect_errors(populate_errors, 'posture_tracking.PostureTrackingSession');
populate_errors = populate_and_collect_errors(populate_errors, 'posture_tracking.PostureTrackingSyncBehavior');

% Ingest PupillometrySessionModel and PupillometrySessionModelData tables
try
    ingest_pupillometry_sessions
catch err
    populate_errors = add_populate_failure(populate_errors, 'ingest_pupillometry_sessions', struct([]), err);
end

%SyncImagingBehavior done here
populate_errors = populate_and_collect_errors(populate_errors, 'imaging_pipeline.SyncImagingBehavior');


% Populate psychometric tables
populate_errors = populate_and_collect_errors(populate_errors, 'behavior.TowersSessionPsych');
populate_errors = populate_and_collect_errors(populate_errors, 'behavior.TowersSubjectCumulativePsych');
populate_errors = populate_and_collect_errors(populate_errors, 'behavior.TowersSubjectCumulativePsychLevel');
populate_errors = populate_and_collect_errors(populate_errors, 'behavior.TowersSessionPsychTask');

% Sessions still without records 3 days after they ran (e.g. the behavior file
% never reached cup) go to automation_pipeline_error_notification in one
% message, at most once a day. Nothing flags them bad any more (only runs
% aborted before saving, by the rig's copy job).
try
    report_sessions_missing_records(@find_sessions_missing_records);
catch err
    populate_errors = add_populate_failure(populate_errors, 'report_sessions_missing_records', struct([]), err);
end

report_populate_errors(populate_errors);
