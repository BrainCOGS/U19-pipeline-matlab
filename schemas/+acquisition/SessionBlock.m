%{
-> acquisition.Session
block                       : tinyint                       # block number
---
is_bad_block               : tinyint                       #check if block has              
%}

classdef SessionBlock < dj.Imported
    properties
        keySource =  acquisition.Session & struct('is_bad_session', 0);
    end
    methods(Access=protected)
        function makeTuples(self, key)
            
            [status, data] = lab.utils.read_behavior_file(key);
            if status
                %Check if it is a real behavioral file (the key source has
                %every task's sessions)
                if isfield(data, 'log') && isfield(data.log, 'session')
                    %Insert Blocks and trails from BehFile. Errors are
                    %thrown, not printed, so populate returns the failed key
                    %and populate_tables reports it to Slack.
                    try
                        self.insertSessionBlockFromFile(key, data.log)
                    catch err
                        throw(addCause(MException('acquisition:SessionBlock:InsertFailed', ...
                            'Could not insert the blocks of session %s %s #%d: %s', ...
                            key.subject_fullname, key.session_date, key.session_number, ...
                            err.message), err));
                    end
                else
                    fprintf('No Towers blocks in the behavioral file of session %s %s #%d\n', ...
                        key.subject_fullname, key.session_date, key.session_number)
                end
            else
                days_from_session = days(datetime('now') - datetime(key.session_date));
                if days_from_session > 3
                    update(acquisition.Session & key, 'is_bad_session', 1);
                end
            end
            
        end
        
    end
    
    % Public methods
    methods
        function insertSessionBlockFromFile(self, key,log)
            % Insert blocks and blocktrials record from behavioralfile
            % Called at the end of training or when populating towersBlock
            % Input
            % self = behavior.TowersBlock instance
            % key  = behavior.TowersSession key (subject_fullname, date, session_no)
            % log  = behavioral file as stored in Virmen
            
            %A file without blocks has nothing to insert. Such sessions
            %are normally flagged is_bad_session (0 trials) by Session.
            if isempty(log.block)
                error('acquisition:SessionBlock:NoBlocks', ...
                    'The behavior file of session %s %s #%d has no blocks', ...
                    key.subject_fullname, key.session_date, key.session_number);
            end

            total_trials = 0;
            for iBlock = 1:length(log.block)
                block_tuple = key;
                block_tuple.block = iBlock;

                %A block that never ran can store trial as [] instead of
                %an empty struct
                trial = log.block(iBlock).trial;
                if isstruct(trial) && isfield(trial, 'choice')
                    nTrials = length([trial.choice]);
                else
                    nTrials = 0;
                end
                for itrial = 1:nTrials
                    trial_tuple = block_tuple;
                    trial_tuple.trial_idx = itrial;

                    %Concatenate info from all trials before insert
                    total_trials = total_trials + 1;
                    trial_struct(total_trials) = trial_tuple;

                end

                %A block without trials is a bad block
                block_tuple.is_bad_block = double(nTrials == 0);

                %Concatenate info from all blocks before insert
                block_struct(iBlock) = block_tuple;

            end

            %Single insert for all session
            self.insert(block_struct);
            if total_trials > 0 && ~startsWith(key.subject_fullname, 'testuser')
                insert(acquisition.SessionBlockTrial, trial_struct)
            end
            
        end
    end
end



