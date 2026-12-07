%{
-> acquisition.Session
-----
stimulus_set:          tinyint   # an integer that describes a particular set of stimuli in a trial
ball_squal:            float     # quality measure of ball data
rewarded_side=null:    blob      # Left or Right X number trials
chosen_side=null:      blob      # Left or Right X number trials
maze_id=null:          blob      # level X number trials
num_towers_r=null:     blob      # Number of towers shown to the right x number of trials
num_towers_l=null:     blob      # Number of towers shown to the left x tumber of trials
%}

classdef TowersSession < dj.Imported
    
    properties
        keySource = acquisition.Session & struct('task', 'Towers') & struct('is_bad_session', 0);
    end
    
    methods(Access=protected)
        
        function makeTuples(self, key)
            
            %Get behavioral file to load
            data_dir = fetch1(acquisition.SessionStarted & key, 'new_remote_path_behavior_file');
            
            
            %Load behavioral file
            try
                [~, data_dir] = lab.utils.get_path_from_official_dir(data_dir);
                data = load(data_dir,'log');
                log = data.log;
                status = 1;
            catch
                disp(['Could not open behavioral file: ', data_dir])
                status = 0;
            end
            if status
                %Check if it is a real behavioral file
                if isfield(log, 'session')
                    %Insert Blocks and trails from BehFile. Errors are
                    %thrown, not printed, so populate returns the failed key
                    %and populate_tables reports it to Slack.
                    try
                        self.insertTowersSessionFromFile(key, log);
                    catch err
                        throw(addCause(MException('behavior:TowersSession:InsertFailed', ...
                            'Could not insert the session of %s: %s', data_dir, err.message), err));
                    end
                else
                    disp(['File does not match expected Towers behavioral file: ', data_dir])
                end
            else
                days_from_session = days(datetime('now') - datetime(key.session_date));
                if days_from_session > 3
                    update(acquisition.Session & key, 'is_bad_session', 1);
                end
            end
            
        end
    end
    
    methods
        
        function insertTowersSessionFromFile(self, key,  log)
            % Insert towers session record from behavioralfile
            % Called at the end of training or when populating TowersSession
            % Input
            % self = behavior.Session instance
            % key  = acquisition.Session key (subject_fullname, date, session_no)
            % log  = behavioral file as stored in Virmen
            
            %Write stimulus_set
            if isstruct(log.animal) && isfield(log.animal, 'stimulusSet') && ~isnan(log.animal.stimulusSet)
                key.stimulus_set = log.animal.stimulusSet;
            else
                key.stimulus_set = -1;
            end
            
            %Initialize variables to concatenate
            key.rewarded_side = [];
            key.chosen_side = [];
            key.maze_id = [];
            key.num_towers_r = [];
            key.num_towers_l = [];
            
            %For each block get all variables
            for block_idx = 1:length(log.block)
                trialstruct = log.block(block_idx);
                
                % Get only "complete" trials (sometimes behavioral file has a lot of empty ones)
                nTrials = length([trialstruct.trial.choice]);
                trialstruct.trial = trialstruct.trial(1:nTrials);
                
                if(~isempty(trialstruct.trial))
                    
                    rewarded_side = double([trialstruct.trial.trialType]);
                    chosen_side = double([trialstruct.trial.choice]);
                    %Repeat maze id for each trial
                    maze_id = repmat(trialstruct.mazeID, size(chosen_side));
                    
                    %Separate cueCombo to get towersR and towersL
                    some_empty_towers = 0;
                    if ~isfield(trialstruct.trial, 'cueCombo')
                        allCues = {trialstruct.trial.cuePos};
                        num_towers_l = cellfun(@(v) length(v{1}), allCues);
                        num_towers_r = cellfun(@(v) length(v{2}), allCues);

                    else
                        cueCombo = {trialstruct.trial.cueCombo};
                        %Check for trials without any towers
                        if iscell(cueCombo{1})
                            for j=1:length(cueCombo)
                                if all(cellfun(@isempty, cueCombo{j}))
                                    some_empty_towers = 1;
                                    break
                                end
                            end
                        end

                        if ~some_empty_towers
                            num_towers_r = cellfun(@(x) sum(x(Choice.R,:)), cueCombo);
                            num_towers_l = cellfun(@(x) sum(x(Choice.L,:)), cueCombo);
                        else
                            num_towers_l = [];
                            num_towers_r = [];
                            for j=1:length(cueCombo)
                                num_towers_l = [num_towers_l sum(cueCombo{j}{Choice.L})];
                                num_towers_r = [num_towers_r sum(cueCombo{j}{Choice.R})];
                            end
                        end
                    end
                    
                    %Concatenate variables
                    key.rewarded_side = [key.rewarded_side rewarded_side];
                    key.chosen_side = [key.chosen_side chosen_side];
                    key.maze_id = [key.maze_id maze_id];
                    key.num_towers_r = [key.num_towers_r num_towers_r];
                    key.num_towers_l = [key.num_towers_l num_towers_l];
                end
                
            end
            
            %Support when behavioral files has 2 "versions"
            if length(log.version) > 1
                log.version = log.version(1);
            end
            
            % Squal not saved in behavorial file before 2020-11-01
            if isfield(log.version.rig, 'squal')
                key.ball_squal = log.version.rig.squal;
            else
                key.ball_squal = -1;
            end
            
            %Finally insert record
            self.insert(key);
            
            
        end
        
        function update_towers_session_data(self, keys)
            
            
            original_data = fetch(self & keys, '*');
            
            for i=1:length(keys)
                
                [i length(keys)]
                
                [status, data] = lab.utils.read_behavior_file(keys(i));
                
                
                if status
                    log = data.log;
                    
                    %Initialize variables to concatenate
                    key.rewarded_side = [];
                    key.chosen_side = [];
                    key.maze_id = [];
                    key.num_towers_r = [];
                    key.num_towers_l = [];
                    
                    %For each block get all variables
                    for block_idx = 1:length(log.block)
                        trialstruct = log.block(block_idx);
                        
                        % Get only "complete" trials (sometimes behavioral file has a lot of empty ones)
                        nTrials = length([trialstruct.trial.choice]);
                        trialstruct.trial = trialstruct.trial(1:nTrials);
                        
                        rewarded_side = double([trialstruct.trial.trialType]);
                        chosen_side = double([trialstruct.trial.choice]);
                        %Repeat maze id for each trial
                        maze_id = repmat(trialstruct.mazeID, size(chosen_side));
                        
                        %Separate cueCombo to get towersR and towersL
                        some_empty_towers = 0;
                        cueCombo = {trialstruct.trial.cueCombo};
                        %Check for trials without any towers
                        if iscell(cueCombo{1})
                            for j=1:length(cueCombo)
                                if all(cellfun(@isempty, cueCombo{j}))
                                    some_empty_towers = 1;
                                    break
                                end
                            end
                        end
                        
                        if ~some_empty_towers
                            num_towers_r = cellfun(@(x) sum(x(Choice.R,:)), cueCombo);
                            num_towers_l = cellfun(@(x) sum(x(Choice.L,:)), cueCombo);
                        else
                            num_towers_l = [];
                            num_towers_r = [];
                            for j=1:length(cueCombo)
                                num_towers_l = [num_towers_l sum(cueCombo{j}{Choice.L})];
                                num_towers_r = [num_towers_r sum(cueCombo{j}{Choice.R})];
                            end
                        end
                        
                        
                        %Concatenate variables
                        key.rewarded_side = [key.rewarded_side rewarded_side];
                        key.chosen_side = [key.chosen_side chosen_side];
                        key.maze_id = [key.maze_id maze_id];
                        key.num_towers_r = [key.num_towers_r num_towers_r];
                        key.num_towers_l = [key.num_towers_l num_towers_l];
                        
                    end
                    
                    if (length(original_data(i).rewarded_side) ~= length(key.rewarded_side))
                        update(self & keys(i), 'rewarded_side', key.rewarded_side);
                    end
                    if (length(original_data(i).chosen_side) ~= length(key.chosen_side))
                        update(self & keys(i), 'chosen_side', key.chosen_side);
                    end
                    if (length(original_data(i).maze_id) ~= length(key.maze_id))
                        update(self & keys(i), 'maze_id', key.maze_id);
                    end
                    if (length(original_data(i).num_towers_r) ~= length(key.num_towers_r))
                        update(self & keys(i), 'num_towers_r', key.num_towers_r);
                    end
                    if (length(original_data(i).num_towers_l) ~= length(key.num_towers_l))
                        update(self & keys(i), 'num_towers_l', key.num_towers_l);
                    end
                    
                end
            end
        end
        
    end
    
end