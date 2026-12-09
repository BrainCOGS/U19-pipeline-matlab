%{
# General information of a session
-> acquisition.SessionStarted
---
session_start_time          : datetime                      # start time
session_end_time=null       : datetime                      # end time
(session_location) -> lab.Location
-> task.TaskLevelParameterSet
stimulus_bank = ''          : varchar(255)                  # path to the function to generate the stimulus
stimulus_commit = ''        : varchar(64)                   # git hash for the version of the function
stimulus_set                : tinyint                       # an integer that describes a particular set of stimuli in a trial
session_performance         : float                         # percentage correct on this session
num_trials=-1               : int(11)                       # Number of trials for the session
num_trials_try=null         : tinyblob                      # Accumulative number of trials for each try of the session
session_narrative = ''      : varchar(512)                  # descriptive string
session_protocol=null       : varchar(255)                  # function and parameters to generate the stimulus
session_code_version=null   : blob                          # code version of the stimulus, usually two numbers "maze_version=2.1, code_version = 4.0". In the future: a githash?
is_bad_session=0            : tinyint                       # Flag that indicates if this session had any issues
session_comments=''         : varchar(2048)                 # Text to indicate some particularity of the session (e.g. state the issues in a bad session)
%}
 
classdef Session < dj.Imported
    
    properties
        % Sessions without a readable file are retried every run instead of
        % being marked invalid, and find_sessions_missing_records keeps
        % reporting them until they are ingested or flagged by hand. Every
        % task: any ViRMEn file with log.session is ingested (AirPuffs and
        % LinearTrack sessions were). Not bounded by is_finished: the rig
        % sets it only after its own insert succeeds, so a saved session
        % can be left unfinished. A run aborted before saving costs one
        % failed file lookup per run until it is flagged invalid_session.
        keySource =  acquisition.SessionStarted & struct('invalid_session', 0);
    end
 
    methods(Access=protected)
 
        function makeTuples(self, key)
            
            % Only the log variable is read, whatever the task: it is all
            % that is ingested, and a file without one isn't loaded in full
            % on every run.
            [status, data] = lab.utils.read_behavior_file(key, [], true);

            if status
                %Check if it is a real behavioral file. If not, it is thrown
                %so populate_tables reports why the session isn't ingested;
                %someone flags it invalid_session.
                if ~(isfield(data,'log') && isfield(data.log, 'session'))
                    error('acquisition:Session:NotABehaviorFile', ...
                        'The behavior file of session %s %s #%d has no log.session; flag it invalid_session if it is not a ViRMEn session', ...
                        key.subject_fullname, key.session_date, key.session_number);
                end
                %Errors inserting the session row are thrown, not printed, so
                %populate returns the failed key and populate_tables reports
                %it to Slack.
                try
                    self.insertSessionRowFromFile_Towers(key, data.log);
                catch err
                    throw(addCause(MException('acquisition:Session:InsertFailed', ...
                        'Could not insert session %s %s #%d: %s', ...
                        key.subject_fullname, key.session_date, key.session_number, ...
                        err.message), err));
                end
                %A failure in the follow-up records (water, manipulations,
                %subtasks, video) doesn't stop the session and everything
                %after it being ingested. The row is in, so populate never
                %tries them again: the failure is kept for populate_tables,
                %which reports it with the populate errors.
                try
                    self.insertSessionDetailsFromFile_Towers(key, data.log);
                catch err
                    warning('acquisition:Session:DetailsFailed', ...
                        'Session %s %s #%d was inserted, but not all its records: %s', ...
                        key.subject_fullname, key.session_date, key.session_number, err.message);
                    session_details_failures(key, addCause(MException( ...
                        'acquisition:Session:DetailsFailed', ...
                        ['Session %s %s #%d was inserted without all its records ' ...
                         '(water, manipulations, subtasks, video), which are not ' ...
                         'tried again; add the missing ones by hand: %s'], ...
                        key.subject_fullname, key.session_date, key.session_number, ...
                        err.message), err));
                end
            end
            % A file that can't be read yet is usually still being copied
            % from the rig, so the session is tried again on the next run.
            % It is not marked invalid: find_sessions_missing_records lists
            % sessions still without records after 3 days, and someone
            % decides whether they are invalid.

        end
    end
 
 
    methods
 
        function insertSessionFromFile_Towers(self,key,log)
            % Insert session record from behavioralfile in towersTask
            % Called at the end of training (on the rig) and by ingestion
            % scripts; populate calls the two steps itself.
            % Input
            % self         = acquisition.Session instance
            % key  = structure with required fields: (subject_fullname, date, session_no)
            % log          = behavioral file as stored in Virmen

            self.insertSessionRowFromFile_Towers(key, log);
            self.insertSessionDetailsFromFile_Towers(key, log);
        end

        function insertSessionRowFromFile_Towers(self,key,log)
            % Insert the acquisition.Session row itself from the behavioral file

            key.session_start_time = sprintf('%d-%02d-%02d %02d:%02d:00', log.session.start(1), log.session.start(2), log.session.start(3), log.session.start(4), log.session.start(5));
            key.session_end_time = sprintf('%d-%02d-%02d %02d:%02d:00', log.session.end(1), log.session.end(2), log.session.end(3), log.session.end(4), log.session.end(5));
 
            key.stimulus_bank = log.block.stimulusBank;
            % The task the session was started as, not always Towers:
            % AirPuffs and LinearTrack sessions are stored as such, and the
            % Towers tables take only Towers sessions. Set below, once the
            % level is known, as (task, level, set_id) must be a
            % task.TaskLevelParameterSet row.
            started_task = fetch1(acquisition.SessionStarted & struct( ...
                'subject_fullname', key.subject_fullname, ...
                'session_date', key.session_date, ...
                'session_number', key.session_number), 'task');
 
            %Support when behavioral files has 2 "versions"
            if length(log.version) > 1
                log.version = log.version(1);
            end
 
            % Check if location exist, and if not insert it
            lab.utils.check_location(log.version.rig.rig);
            key.session_location = log.version.rig.rig;
 
            key.set_id = 1;
 
            %Get session_performance
            [key.session_performance, ~, key.level, key.stimulus_bank] = self.getSessionPerformance(log.block);

            % (task, level, set_id) must be a task.TaskLevelParameterSet row.
            % It has AirPuffs levels 0-13 (not 8) and LinearTrack level 1;
            % ingest_task_tables adds only Towers ones. A missing level says
            % so, instead of the foreign key's error, and the session is
            % reported until the level is added. It is not stored as Towers:
            % the Towers tables would then take it as a Towers session.
            % Checked against the database on 2026-12-08: every session
            % started since 2021 is Towers, and the 1,385 AirPuffs and
            % LinearTrack sessions (2019-2020) were already stored with their
            % own task and have no TowersSession, SessionManipulation or
            % OptogeneticSession rows. So this changes nothing for the rig's
            % insert or for the tables restricted to task = "Towers" unless
            % another task is run again, and then its levels need adding to
            % task.TaskLevelParameterSet first.
            key.task = started_task;
            if ~exists(task.TaskLevelParameterSet & ...
                    struct('task', started_task, 'level', key.level, 'set_id', key.set_id))
                error('acquisition:Session:TaskLevelMissing', ...
                    ['Session %s %s #%d: task.TaskLevelParameterSet has no %s level %d ' ...
                     '(set %d); add it and the session is ingested on the next run'], ...
                    key.subject_fullname, key.session_date, key.session_number, ...
                    started_task, key.level, key.set_id);
            end

            %Check for log.animal.protocol in file, not all beh files have it
            if isstruct(log.animal) && isfield(log.animal, 'protocol')
                protocol3 = func2str(log.animal.protocol);
            else
                protocol3 = '';
            end
 
            %Prepare session_protocol
            session_protocol = [ func2str(log.version.code) '.m' ' ', ...
                log.version.name '.mat' ' ', ...
                protocol3];
 
            key.session_protocol = session_protocol;
 
            %Get commit version of session
            if isfield(log.version, 'repository')
                if ischar(log.version.repository)
                    commit = strsplit(log.version.repository);
                    commit = commit{1};
                else
                    commit = '';
                end
            else
                commit = '';
            end

            
            key.stimulus_commit   = commit;
 
 
            %Session code_version
            key.session_code_version = {log.version.mazeVersion, log.version.codeVersion};
 
            %Get num_trials & num_trials_try
            if isfield(log, 'numTrials') && isfield(log, 'numTrialsTry')
                key.num_trials       = log.numTrials;
                key.num_trials_try   = log.numTrialsTry;
            else
                key.num_trials       = -1;
                key.num_trials_try   = [];
            end

            if key.num_trials == -1 || key.num_trials == 0
                key.is_bad_session = 1;
            end
 
            %and insert this session:
            insert(acquisition.Session, key)
        end

        function insertSessionDetailsFromFile_Towers(self,key,log) %#ok<INUSL>
            % Insert the records that go with an inserted session: water
            % earned, manipulations, subtasks and video

            %Update water earned from behavioral file
            water_earned_key = struct();
            water_earned_key.subject_fullname = key.subject_fullname;
            water_earned_key.session_date = key.session_date;
            updateWaterEarnedFromFile(action.WaterAdministration, water_earned_key, log);
            water_earned_ind_key = struct();
            water_earned_ind_key.subject_fullname = key.subject_fullname;
            updateIndividualWaterEarnedFromFile(action.WaterAdministrationIndividual, water_earned_ind_key, log);
 
            %Insert sessionManipulation if present
            session_key = struct();
            session_key.subject_fullname = key.subject_fullname;
            session_key.session_date     = key.session_date;
            session_key.session_number   = key.session_number;
            insertSessionManipulation(acquisition.SessionManipulation, session_key, log);
            insertSessionSubtask(acquisition.SessionSubtask, session_key, log);
 
            if isfield(log.animal, 'pupillometry_video_acq_struct')
                insertSessionVideo(acquisition.SessionVideo, ...
                    session_key,'pupillometry', ...
                    log.animal.pupillometry_video_acq_struct.local_video_name, ...
                    log.animal.pupillometry_video_acq_struct.remote_video_name)
            elseif isfield(log.animal, 'video_acq_struct')
                 insertSessionVideo(acquisition.SessionVideo, ...
                    session_key,log.animal.video_acq_struct.video_type, ...
                    log.animal.video_acq_struct.local_video_name, ...
                    log.animal.video_acq_struct.remote_video_name)
            end

            
        end
 
        function updateSessionFromFile_Towers(self,key,log)
            % Update session record from behavioralfile in towersTask
            % Called at the end of training or when populating session
            % Input
            % self         = acquisition.Session instance
            % key  = structure with required fields: (subject_fullname, date, session_no)
            % log          = behavioral file as stored in Virmen
 
            %Update end time
            session_end_time = sprintf('%d-%02d-%02d %02d:%02d:00', log.session.end(1), log.session.end(2), log.session.end(3), log.session.end(4), log.session.end(5));
            update(acquisition.Session & key, 'session_end_time', session_end_time)
 
            %Support when behavioral files has 2 "versions"
            if length(log.version) > 1
                log.version = log.version(1);
            end
 
            % Check if location exist, and if not insert it
            lab.utils.check_location(log.version.rig.rig);
            session_location = log.version.rig.rig;
            update(acquisition.Session & key, 'session_location', session_location)
 
            %Get session_performance
            [session_performance, ~, level] = self.getSessionPerformance(log.block);
            update(acquisition.Session & key, 'session_performance', session_performance)
            update(acquisition.Session & key, 'level', level)
 
            %Get num_trials & num_trials_try
            if isfield(log, 'numTrials') && isfield(log, 'numTrialsTry')
                num_trials       = log.numTrials;
                num_trials_try   = log.numTrialsTry;
            else
                num_trials       = -1;
                num_trials_try   = [];
            end
 
            update(acquisition.Session & key, 'num_trials', num_trials)
            update(acquisition.Session & key, 'num_trials_try', num_trials_try)
 
            %Update water earned from behavioral file
            water_earned_key = struct();
            water_earned_key.subject_fullname = key.subject_fullname;
            water_earned_key.session_date = key.session_date;
            updateWaterEarnedFromFile(action.WaterAdministration, water_earned_key, log);
            water_earned_ind_key = struct();
            water_earned_ind_key.subject_fullname = key.subject_fullname;
            updateIndividualWaterEarnedFromFile(action.WaterAdministrationIndividual, water_earned_ind_key, log);
            %updateIndividualWaterEarnedFromFile(action.WaterAdministrationIndividual, log);
 
            %Insert sessionManipulation if present
            session_key = struct();
            session_key.subject_fullname = key.subject_fullname;
            session_key.session_date     = key.session_date;
            session_key.session_number   = key.session_number;
            insertSessionManipulation(acquisition.SessionManipulation, session_key, log);
            insertSessionSubtask(acquisition.SessionSubtask, session_key, log);
 
            if isfield(log.animal, 'pupillometry_video_acq_struct')
                insertSessionVideo(acquisition.SessionVideo, ...
                    session_key,'pupillometry', ...
                    log.animal.pupillometry_video_acq_struct.local_video_name, ...
                    log.animal.pupillometry_video_acq_struct.remote_video_name)
            elseif isfield(log.animal, 'video_acq_struct')
                 insertSessionVideo(acquisition.SessionVideo, ...
                    session_key,log.animal.video_acq_struct.video_type, ...
                    log.animal.video_acq_struct.local_video_name, ...
                    log.animal.video_acq_struct.remote_video_name)
            end
            
        end
 
        function [session_performance, num_trials, level, stimulus_bank] = getSessionPerformance(self, block)
            % Calculate SessionPerformance for session
            % Inputs
            % block         = block field of behavioral file
            % Outputs
            % performance   = performance during session
            % num_trials    = number of trials in session
            % level         = last level (maze) in session
            % stimulus_bank = path to stimulus bank used during session
 
             %Get session_performance
            correct_number = 0;
            num_trials = 0;
            for block_idx = 1:length(block)
                trialstruct = block(block_idx);
 
                %Get stimulus_bank and level from last block of session
                stimulus_bank = trialstruct.stimulusBank;
                level = trialstruct.mainMazeID;
 
                %Calculate correct trials for block
                for itrial = 1:length(trialstruct.trial)
                    trial = trialstruct.trial(itrial);
                    if isempty(trial.trialType)
                        break;
                    end
                    if isnumeric(trial.choice)
                        correct_number = correct_number + double(single(trial.trialType) == single(trial.choice));
                    else
                        correct_number = correct_number + strcmp(trial.trialType.char, trial.choice.char);
                    end
                    num_trials = num_trials + 1;
                end
            end
            %Calculate performance, (support when 0 trials)
            if num_trials ~= 0
                session_performance = correct_number*100 / num_trials;
            else
                session_performance = 0;
            end
        end
 
    end
end

