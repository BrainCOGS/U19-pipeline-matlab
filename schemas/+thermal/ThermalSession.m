
%{
# Information of a optogenetic session
-> acquisition.Session
---
-> acquisition.SessionManipulation
-> thermal.ThermalProtocol
-> thermal.ThermalSoftwareParameter
%}

classdef ThermalSession < dj.Imported
    
    properties
        keySource =  acquisition.Session & (acquisition.SessionManipulation & struct('manipulation_type', 'thermal'));
    end
    
    methods(Access=protected)
        
        function makeTuples(self, key)
            
            %Get behavioral file to load
            % fetch, not fetch1: read_behavior_file takes the struct with both
            % fields (fetch1 would keep only the task).
            data_dir = fetch(acquisition.SessionStarted & key, 'task', 'new_remote_path_behavior_file');


            %Load behavioral file
            [status, data] = lab.utils.read_behavior_file(key, data_dir);
            if status
                log = data.log;
            else
                disp(['Could not open behavioral file: ', data_dir.new_remote_path_behavior_file])
            end
            if status
                try
                    %Check if it is a real behavioral file
                    if isfield(log, 'session')
                        %Insert Blocks and trails from BehFile (new and old versions)
                        self.insertSessionFromFile(key, log);
                    else
                        disp(['File does not match expected Towers behavioral file: ', data_dir.new_remote_path_behavior_file])
                    end
                catch err
                    disp(err.message)
                    sprintf('Error in here: %s, %s, %d',err.stack(1).file, err.stack(1).name, err.stack(1).line )
                end
            end
            
        end
        
    end
    
    methods
        
        function insertSessionFromFile(self, key, log)
            %insert thermal manipulation session record based on behavioral file
            %Inputs
            % key      = session info structure (subject_fullname, session_date, session_number)
            % log      = loaded information from behavioral file
            
            key.manipulation_type = 'thermal';
            
            %%%%%%%%%%%%%%%%%%%%%%%
            %%%% fill here read corresponding manipulation data for each session
            %Get thermal manipulation protocol from behavioral file
            key.thermal_protocol_id = 1
            
            %Get software params from behavioral file (check if they exist on db)
            key.software_parameter_set_id = 1 
            %%%%%%%%%%%%%%%%%%%%%%%
            
            %Get trial info
            trial_structure = get_manipulation_trial_data(thermal.ThermalSessionTrial,key, log);
            
            conn = dj.conn;
            conn.startTransaction()
            try
                insert(self, key);
                insert(thermal.ThermalSessionTrial, trial_structure);
                
            catch err
                conn.cancelTransaction
                disp(err.message)
            end
            
            
        end
        
    end
    
end
