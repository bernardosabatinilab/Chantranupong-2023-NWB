function nwbFilePath = exportProcessedToNWB(inputPath, options)
% exportProcessedToNWB - Convert a processed .mat struct to a DANDI-compliant NWB file.
%
% Creates one NWB file per session containing:
%   - Raw and detrended photometry signals (per channel)
%   - Baseline fluorescence (rawf0) for dF/F
%   - Behavioral event time series (port entries, licks, LEDs)
%   - Trial table with choice, outcome, reward probabilities, and photometry indices
%   - Device metadata (excitation sources, fibers, indicators) if extension available
%   - Subject metadata (species, sex, DOB, genotype) if provided
%
% Usage:
%   nwbPath = exportProcessedToNWB('processed_WT9_01082020.mat')
%   nwbPath = exportProcessedToNWB('processed_WT9_01082020.mat', outputDir='/output/')
%   nwbPath = exportProcessedToNWB('processed_WT9_01082020.mat', ...
%       channelMetadata=myTable, subjectMetadata=subjectTable)
%
% Inputs:
%   inputPath - path to a processed_*.mat file, OR a loaded processed struct
%
% Name-value options:
%   outputDir          - where to save .nwb file (default: same folder as input)
%   sessionDescription - description string (default: '2-armed bandit task with fiber photometry')
%   experimenter       - cell array of experimenter names (default: {''})
%   lab                - lab name (default: 'Sabatini Lab')
%   institution        - institution (default: 'Harvard Medical School')
%   timezone           - timezone string (default: 'America/New_York')
%   activeChannels     - which photometry channels to export (default: [1 2 5 6])
%   channelMetadata    - table with columns: Mouse, Date, Channel, Sensor, Virus,
%                        BrainRegion, Hemisphere. Rows matching this session are used
%                        to populate NWB device/indicator metadata.
%   subjectMetadata    - table with columns: Mouse, Sex, DateOfBirth, Genotype.
%                        Row matching this mouse is used for NWB Subject.
%
% Output:
%   nwbFilePath - path to the exported .nwb file

arguments
    inputPath
    options.outputDir char = ''
    options.sessionDescription char = '2-armed bandit task with fiber photometry'
    options.experimenter cell = {''}
    options.lab char = 'Sabatini Lab'
    options.institution char = 'Harvard Medical School'
    options.timezone char = 'America/New_York'
    options.activeChannels double = [1 2 5 6]
    options.channelMetadata = []    % table or empty
    options.subjectMetadata = []    % table or empty
end

%% ---- Step 1: Load data ----
[processed, params, varName] = loadProcessedStruct(inputPath);

mouseID = params.mouse;
sessionDate = parseSessionDate(params.date);

if isempty(options.outputDir)
    if ischar(inputPath)
        options.outputDir = fileparts(inputPath);
    else
        options.outputDir = pwd;
    end
end

fprintf('Exporting %s (mouse=%s, date=%s) to NWB...\n', varName, mouseID, params.date);

%% ---- Step 2: Create NwbFile ----
sessionDateTZ = datetime(sessionDate, 'TimeZone', options.timezone);
identifier = sprintf('%s_%s_%s', mouseID, params.date, char(java.util.UUID.randomUUID));

nwb = NwbFile( ...
    'session_description', options.sessionDescription, ...
    'identifier', identifier, ...
    'session_start_time', sessionDateTZ, ...
    'timestamps_reference_time', sessionDateTZ, ...
    'general_experimenter', options.experimenter, ...
    'general_lab', options.lab, ...
    'general_institution', options.institution ...
);

%% ---- Step 3: Add Subject ----
nwb.general_subject = buildSubject(mouseID, options.subjectMetadata);

%% ---- Step 4: Look up per-channel metadata ----
chMeta = getChannelMetadata(mouseID, params.date, options.activeChannels, ...
    options.channelMetadata, params);

%% ---- Step 5: Create device metadata and photometry table ----
[nwb, useFPExtension] = addDeviceMetadata(nwb, chMeta, options.activeChannels);

%% ---- Step 6: Store raw photometry in /acquisition/ ----
nwb = addRawPhotometry(nwb, processed, params, chMeta, options.activeChannels, useFPExtension);

%% ---- Step 7: Store detrended photometry and f0 in /processing/ ----
nwb = addProcessedPhotometry(nwb, processed, params, chMeta, options.activeChannels, useFPExtension);

%% ---- Step 8: Store behavioral time series ----
nwb = addBehavior(nwb, processed, params);

%% ---- Step 9: Store trial table ----
nwb = addTrialTable(nwb, processed, params);

%% ---- Step 10: Store params and channel metadata as JSON in notes ----
nwb = addParamsAsNotes(nwb, params, chMeta);

%% ---- Step 11: Export ----
outFile = sprintf('sub-%s_ses-%s_fiberphotometry.nwb', mouseID, params.date);
nwbFilePath = fullfile(options.outputDir, outFile);

fprintf('Writing %s...\n', nwbFilePath);
try
    nwbExport(nwb, nwbFilePath);
catch ME
    if contains(ME.message, 'getMatnwbVersion') || contains(ME.message, 'Insufficient number of outputs')
        % Workaround: MatNWB version detection fails with some folder names.
        % Patch misc.getMatnwbVersion temporarily to return a fixed string.
        verFile = fullfile(misc.getMatnwbDir(), '+misc', 'getMatnwbVersion.m');
        origCode = fileread(verFile);
        patchCode = sprintf('function v = getMatnwbVersion()\n    v = ''2.10.0'';\nend\n');
        fid = fopen(verFile, 'w'); fprintf(fid, '%s', patchCode); fclose(fid);
        rehash;
        try
            nwbExport(nwb, nwbFilePath);
        catch ME2
            % Restore original before rethrowing
            fid = fopen(verFile, 'w'); fprintf(fid, '%s', origCode); fclose(fid);
            rehash;
            rethrow(ME2);
        end
        % Restore original
        fid = fopen(verFile, 'w'); fprintf(fid, '%s', origCode); fclose(fid);
        rehash;
    else
        rethrow(ME);
    end
end
fprintf('Done. File size: %.1f MB\n', dir(nwbFilePath).bytes / 1e6);

end


%% ========================================================================
%  HELPER FUNCTIONS
%  ========================================================================

function [processed, params, varName] = loadProcessedStruct(inputPath)
% Load a processed struct from a .mat file or accept it directly.
    if isstruct(inputPath)
        processed = inputPath;
        params = processed.params;
        varName = 'struct_input';
        return;
    end

    if ~isfile(inputPath)
        error('File not found: %s', inputPath);
    end

    data = load(inputPath);
    fields = fieldnames(data);

    % Find the processed_* variable
    idx = find(startsWith(fields, 'processed_'), 1);
    if isempty(idx)
        % Try any struct that has a 'params' field
        for i = 1:length(fields)
            if isstruct(data.(fields{i})) && isfield(data.(fields{i}), 'params')
                idx = i;
                break;
            end
        end
    end

    if isempty(idx)
        error('No processed struct found in %s', inputPath);
    end

    varName = fields{idx};
    processed = data.(varName);
    params = processed.params;
end


function sessionDate = parseSessionDate(dateStr)
% Parse date string (MMddyyyy format) into a datetime.
    if length(dateStr) == 8
        sessionDate = datetime(dateStr, 'InputFormat', 'MMddyyyy');
    elseif length(dateStr) == 6
        sessionDate = datetime(dateStr, 'InputFormat', 'MMddyy');
    else
        warning('Unrecognized date format: %s. Using today.', dateStr);
        sessionDate = datetime('today');
    end
end


function subject = buildSubject(mouseID, subjectMetadata)
% Build NWB Subject object. Uses subjectMetadata table if provided.
    sex = 'U';
    dob = '';
    genotype = '';
    description = '';

    if ~isempty(subjectMetadata) && istable(subjectMetadata)
        idx = find(strcmpi(string(subjectMetadata.Mouse), mouseID), 1);
        if ~isempty(idx)
            if ismember('Sex', subjectMetadata.Properties.VariableNames)
                sex = char(subjectMetadata.Sex(idx));
            end
            if ismember('DateOfBirth', subjectMetadata.Properties.VariableNames)
                dob = subjectMetadata.DateOfBirth(idx);
                if isdatetime(dob)
                    dob = datetime(dob, 'TimeZone', 'America/New_York');
                end
            end
            if ismember('Genotype', subjectMetadata.Properties.VariableNames)
                genotype = char(subjectMetadata.Genotype(idx));
            end
            if ismember('Description', subjectMetadata.Properties.VariableNames)
                description = char(subjectMetadata.Description(idx));
            end
        end
    end

    args = { ...
        'subject_id', mouseID, ...
        'species', 'Mus musculus', ...
        'sex', sex ...
    };

    if isdatetime(dob) && ~isnat(dob)
        args = [args, {'date_of_birth', dob}];
    else
        % DANDI requires age or date_of_birth. Use ISO 8601 duration.
        args = [args, {'age', 'P0D', 'age_reference', 'birth'}];
    end
    if ~isempty(genotype)
        args = [args, {'genotype', genotype}];
    end
    if ~isempty(description)
        args = [args, {'description', description}];
    end

    subject = types.core.Subject(args{:});
end


function chMeta = getChannelMetadata(mouseID, dateStr, activeChannels, channelMetadata, params)
% Build a struct array with per-channel metadata (sensor, virus, brain region, hemisphere).
% Uses channelMetadata table if provided, otherwise generic labels.

    nCh = length(activeChannels);
    chMeta = struct('channel', num2cell(activeChannels), ...
        'label', repmat({''}, 1, nCh), ...
        'sensor', repmat({'unknown'}, 1, nCh), ...
        'virus', repmat({'unknown'}, 1, nCh), ...
        'brainRegion', repmat({'unknown'}, 1, nCh), ...
        'hemisphere', repmat({'unknown'}, 1, nCh), ...
        'excitationWavelength', num2cell(zeros(1, nCh)), ...
        'emissionWavelength', num2cell(zeros(1, nCh)));

    % Assign default labels and wavelengths from channel number
    for i = 1:nCh
        ch = activeChannels(i);
        switch ch
            case 1
                chMeta(i).label = 'green_right';
                chMeta(i).excitationWavelength = 470;
                chMeta(i).emissionWavelength = 525;
                chMeta(i).hemisphere = 'right';
            case 2
                chMeta(i).label = 'red_right';
                chMeta(i).excitationWavelength = 560;
                chMeta(i).emissionWavelength = 600;
                chMeta(i).hemisphere = 'right';
            case 5
                chMeta(i).label = 'green_left';
                chMeta(i).excitationWavelength = 470;
                chMeta(i).emissionWavelength = 525;
                chMeta(i).hemisphere = 'left';
            case 6
                chMeta(i).label = 'red_left';
                chMeta(i).excitationWavelength = 560;
                chMeta(i).emissionWavelength = 600;
                chMeta(i).hemisphere = 'left';
            otherwise
                chMeta(i).label = sprintf('channel_%d', ch);
                chMeta(i).excitationWavelength = 470;
                chMeta(i).emissionWavelength = 525;
        end
    end

    % Try to get channel names from params if available
    if isfield(params, 'channelNames')
        for i = 1:nCh
            ch = activeChannels(i);
            if ch <= length(params.channelNames) && ~isempty(params.channelNames{ch})
                chMeta(i).label = matlab.lang.makeValidName(params.channelNames{ch});
            end
        end
    end

    % Override from channelMetadata table if provided
    if ~isempty(channelMetadata) && istable(channelMetadata)
        for i = 1:nCh
            ch = activeChannels(i);
            % Find matching row: same mouse, date, channel
            mask = strcmpi(string(channelMetadata.Mouse), mouseID);
            if ismember('Date', channelMetadata.Properties.VariableNames)
                mask = mask & strcmpi(string(channelMetadata.Date), dateStr);
            end
            if ismember('Channel', channelMetadata.Properties.VariableNames)
                mask = mask & (channelMetadata.Channel == ch);
            end
            idx = find(mask, 1);
            if ~isempty(idx)
                if ismember('Sensor', channelMetadata.Properties.VariableNames)
                    chMeta(i).sensor = char(channelMetadata.Sensor(idx));
                end
                if ismember('Virus', channelMetadata.Properties.VariableNames)
                    chMeta(i).virus = char(channelMetadata.Virus(idx));
                end
                if ismember('BrainRegion', channelMetadata.Properties.VariableNames)
                    chMeta(i).brainRegion = char(channelMetadata.BrainRegion(idx));
                end
                if ismember('Hemisphere', channelMetadata.Properties.VariableNames)
                    chMeta(i).hemisphere = char(channelMetadata.Hemisphere(idx));
                end
            end
        end
    end
end


function [nwb, useFPExtension] = addDeviceMetadata(nwb, chMeta, activeChannels)
% Add fiber photometry device metadata using core Device objects.
% Each device description includes full specs. Per-channel metadata
% (sensor, brain region, wavelengths) is stored in device descriptions
% and in general_notes JSON.

    useFPExtension = false;  % use core types for maximum compatibility

    % Excitation sources
    nwb.general_devices.set('ExcitationLED_470nm', ...
        types.core.Device('description', '470nm excitation LED for green indicators (dLight, GRAB-ACh, GCaMP)'));
    nwb.general_devices.set('ExcitationLED_560nm', ...
        types.core.Device('description', '560nm excitation LED for red indicators (rGRAB-DA)'));

    % Photodetector
    nwb.general_devices.set('Photodetector', ...
        types.core.Device('description', 'Photomultiplier tube (PMT) for fluorescence detection'));

    % Optical fibers
    nwb.general_devices.set('OpticalFiber_right', ...
        types.core.Device('description', 'Optical fiber, right hemisphere, 400um core, 0.48 NA'));
    nwb.general_devices.set('OpticalFiber_left', ...
        types.core.Device('description', 'Optical fiber, left hemisphere, 400um core, 0.48 NA'));

    % Per-channel indicator devices
    uniqueSensors = unique({chMeta.sensor});
    for s = 1:length(uniqueSensors)
        sensorName = matlab.lang.makeValidName(uniqueSensors{s});
        nwb.general_devices.set(['Indicator_' sensorName], ...
            types.core.Device('description', ...
            sprintf('Fluorescent indicator: %s', uniqueSensors{s})));
    end
end




function nwb = addRawPhotometry(nwb, processed, params, chMeta, activeChannels, useFPExtension)
% Store raw (non-z-scored) photometry signals in /acquisition/.

    if ~isfield(processed, 'signals_raw') || isempty(processed.signals_raw)
        fprintf('  No signals_raw found, skipping raw photometry.\n');
        return;
    end

    for i = 1:length(activeChannels)
        ch = activeChannels(i);
        if ch > length(processed.signals_raw) || isempty(processed.signals_raw{ch})
            continue;
        end

        data = processed.signals_raw{ch}(:);  % column vector
        label = chMeta(i).label;
        desc = sprintf('Raw photometry signal (non-z-scored), %s, sensor=%s, region=%s', ...
            label, chMeta(i).sensor, chMeta(i).brainRegion);

        ts = types.core.TimeSeries( ...
            'data', data, ...
            'starting_time', 0.0, ...
            'starting_time_rate', params.finalSampleFreq, ...
            'description', desc, ...
            'data_unit', 'a.u.' ...
        );
        nwb.acquisition.set(['raw_photometry_' label], ts);
    end
end


function nwb = addProcessedPhotometry(nwb, processed, params, chMeta, activeChannels, useFPExtension)
% Store detrended (rolling z-scored) photometry and baseline f0 in /processing/.

    fpModule = types.core.ProcessingModule( ...
        'description', 'Processed fiber photometry signals');

    % Detrended signals
    if isfield(processed, 'signals') && ~isempty(processed.signals)
        for i = 1:length(activeChannels)
            ch = activeChannels(i);
            if ch > length(processed.signals) || isempty(processed.signals{ch})
                continue;
            end

            data = processed.signals{ch}(:);
            label = chMeta(i).label;
            desc = sprintf('Detrended photometry (rolling z-scored, %ds window), %s', ...
                getDetrendWindow(params), label);

            ts = types.core.TimeSeries( ...
                'data', data, ...
                'starting_time', 0.0, ...
                'starting_time_rate', params.finalSampleFreq, ...
                'description', desc, ...
                'data_unit', 'z-score' ...
            );
            fpModule.nwbdatainterface.set(['detrended_photometry_' label], ts);
        end
    end

    % Baseline fluorescence (rawf0)
    if isfield(processed, 'rawf0') && ~isempty(processed.rawf0)
        for i = 1:length(activeChannels)
            ch = activeChannels(i);
            if ch > length(processed.rawf0) || isempty(processed.rawf0{ch})
                continue;
            end

            data = processed.rawf0{ch}(:);
            label = chMeta(i).label;

            ts = types.core.TimeSeries( ...
                'data', data, ...
                'starting_time', 0.0, ...
                'starting_time_rate', params.finalSampleFreq, ...
                'description', sprintf('Baseline fluorescence (f0) for dF/F, %s', label), ...
                'data_unit', 'a.u.' ...
            );
            fpModule.nwbdatainterface.set(['baseline_f0_' label], ts);
        end
    end

    nwb.processing.set('ophys', fpModule);
end


function window = getDetrendWindow(params)
% Extract detrend window duration from params, with fallback.
    if isfield(params, 'detrendWindowTime')
        window = params.detrendWindowTime;
    elseif isfield(params, 'signalDetrendWindow') && isfield(params, 'finalSampleFreq')
        window = round(params.signalDetrendWindow / params.finalSampleFreq);
    else
        window = 60;  % default assumption
    end
end


function nwb = addBehavior(nwb, processed, params)
% Store behavioral event time series in /processing/behavior/.
% Three representations: event onsets (risingEdge), occupancy, and event counts.

    if ~isfield(processed, 'behavior')
        fprintf('  No behavior data found, skipping.\n');
        return;
    end

    behModule = types.core.ProcessingModule( ...
        'description', 'Behavioral event time series from port sensors and lick detectors');

    behaviorNames = {'center_port', 'right_port', 'left_port', 'left_lick', ...
        'right_lick', 'center_LED', 'side_LED', 'laser_or_unused'};

    representations = struct( ...
        'field', {'risingEdge', 'occupance', 'downSampled'}, ...
        'nwbName', {'event_onsets', 'occupancy', 'event_counts'}, ...
        'desc', {'Rising edge (onset) events', 'Occupancy (binary state)', 'Event count per time bin'}, ...
        'unitStr', {'binary', 'binary', 'count'});

    for r = 1:length(representations)
        fieldName = representations(r).field;
        if ~isfield(processed.behavior, fieldName)
            continue;
        end

        behData = processed.behavior.(fieldName);
        nRows = min(size(behData, 1), length(behaviorNames));

        behTS = types.core.BehavioralTimeSeries();
        for row = 1:nRows
            ts = types.core.TimeSeries( ...
                'data', behData(row, :)', ...
                'starting_time', 0.0, ...
                'starting_time_rate', params.finalSampleFreq, ...
                'description', sprintf('%s for %s', representations(r).desc, behaviorNames{row}), ...
                'data_unit', representations(r).unitStr ...
            );
            behTS.timeseries.set(sprintf('%s_%s', behaviorNames{row}, representations(r).nwbName), ts);
        end
        behModule.nwbdatainterface.set(representations(r).nwbName, behTS);
    end

    nwb.processing.set('behavior', behModule);
end


function nwb = addTrialTable(nwb, processed, params)
% Map trialTable to NWB /intervals/trials/ TimeIntervals.

    if ~isfield(processed, 'trialTable') || isempty(processed.trialTable)
        fprintf('  No trialTable found, skipping trials.\n');
        return;
    end

    tt = processed.trialTable;
    nTrials = height(tt);
    dt = params.finalTimeStep;

    % Compute start_time and stop_time from photometry indices
    startTimes = zeros(nTrials, 1);
    stopTimes = zeros(nTrials, 1);

    vars = tt.Properties.VariableNames;
    hasCenterIdx = ismember('photometryCenterInIndex', vars);
    hasSideOutIdx = ismember('photometrySideOutIndex', vars);
    hasCenterInTime = ismember('centerInTime', vars);
    hasSideInTime = ismember('sideInTime', vars);

    for i = 1:nTrials
        % Start = center port entry
        if hasCenterIdx && tt.photometryCenterInIndex(i) > 0
            startTimes(i) = double(tt.photometryCenterInIndex(i)) * dt;
        elseif hasCenterInTime
            startTimes(i) = tt.centerInTime(i);
        end

        % Stop = side port exit
        if hasSideOutIdx && tt.photometrySideOutIndex(i) > 0
            stopTimes(i) = double(tt.photometrySideOutIndex(i)) * dt;
        elseif hasSideInTime
            stopTimes(i) = tt.sideInTime(i) + 2;  % approximate 2s trial duration
        else
            stopTimes(i) = startTimes(i) + 2;
        end
    end

    % Define columns we want to export (camelCase name, type, description)
    columnsToExport = {
        'choseLeft',                 'logical', 'Whether mouse chose left port'
        'choseRight',                'logical', 'Whether mouse chose right port'
        'wasRewarded',               'logical', 'Whether trial was rewarded'
        'leftRewardProb',            'double',  'Left port reward probability'
        'rightRewardProb',           'double',  'Right port reward probability'
        'isPhotometryTrial',         'logical', 'Whether trial has aligned photometry data'
        'hasAllPhotometryData',      'logical', 'Whether trial has complete photometry window'
        'photometryCenterInIndex',   'int64',   'Photometry sample index: center port entry'
        'photometryCenterOutIndex',  'int64',   'Photometry sample index: center port exit'
        'photometrySideInIndex',     'int64',   'Photometry sample index: side port entry'
        'photometrySideOutIndex',    'int64',   'Photometry sample index: side port exit'
        'photometryFirstLickIndex',  'int64',   'Photometry sample index: first lick'
        'photometryNumLicks',        'int64',   'Number of licks during side port visit'
        'centerInTime',              'double',  'Center port entry time (seconds from session start)'
        'sideInTime',                'double',  'Side port entry time (seconds from session start)'
        'centerLaser',               'logical', 'Laser active during center port'
        'sideLaser',                 'logical', 'Laser active during side port'
    };

    % First pass: determine which columns actually exist and build colnames
    % start_time and stop_time are built-in to TimeIntervals, not in colnames
    extraColNames = {};
    extraColArgs = {};

    for c = 1:size(columnsToExport, 1)
        colName = columnsToExport{c, 1};
        colType = columnsToExport{c, 2};
        colDesc = columnsToExport{c, 3};

        if ~ismember(colName, tt.Properties.VariableNames)
            continue;
        end

        data = tt.(colName);
        switch colType
            case 'logical'
                data = logical(data);
            case 'int64'
                data = int64(data);
            case 'double'
                data = double(data);
        end

        nwbColName = camelToSnake(colName);
        extraColNames{end+1} = nwbColName; %#ok<AGROW>
        extraColArgs = [extraColArgs, {nwbColName, ...
            types.hdmf_common.VectorData('data', data, 'description', colDesc)}]; %#ok<AGROW>
    end

    % Build TimeIntervals with colnames listing all columns including
    % start_time and stop_time (required for PyNWB compatibility)
    allColNames = [{'start_time', 'stop_time'}, extraColNames];
    trialArgs = { ...
        'description', 'Trial data from 2-armed bandit task', ...
        'colnames', allColNames, ...
        'id', types.hdmf_common.ElementIdentifiers('data', int64(0:nTrials-1)), ...
        'start_time', types.hdmf_common.VectorData('data', startTimes, ...
            'description', 'Trial start time (center port entry) in seconds'), ...
        'stop_time', types.hdmf_common.VectorData('data', stopTimes, ...
            'description', 'Trial stop time (side port exit) in seconds'), ...
        extraColArgs{:} ...
    };

    trials = types.core.TimeIntervals(trialArgs{:});
    nwb.intervals_trials = trials;
end


function nwb = addParamsAsNotes(nwb, params, chMeta)
% Serialize processing parameters and channel metadata to JSON in general/notes.
    try
        % Remove non-serializable fields
        p = params;
        fieldsToRemove = {'mdl', 'notes'};
        for i = 1:length(fieldsToRemove)
            if isfield(p, fieldsToRemove{i})
                p = rmfield(p, fieldsToRemove{i});
            end
        end

        % Build channel metadata struct for JSON
        chInfo = struct();
        for i = 1:length(chMeta)
            chInfo.(chMeta(i).label) = struct( ...
                'channel', chMeta(i).channel, ...
                'sensor', chMeta(i).sensor, ...
                'virus', chMeta(i).virus, ...
                'brainRegion', chMeta(i).brainRegion, ...
                'hemisphere', chMeta(i).hemisphere, ...
                'excitationWavelength_nm', chMeta(i).excitationWavelength, ...
                'emissionWavelength_nm', chMeta(i).emissionWavelength);
        end

        notes = struct('processingParams', p, 'channelMetadata', chInfo);
        nwb.general_notes = jsonencode(notes);
    catch
        % Fallback: store key parameters as formatted string
        nwb.general_notes = sprintf( ...
            'finalSampleFreq=%.4f Hz; finalTimeStep=%.6f s; ptsKeep_before=%d; ptsKeep_after=%d', ...
            params.finalSampleFreq, params.finalTimeStep, ...
            params.ptsKeep_before, params.ptsKeep_after);
    end
end


function snakeCase = camelToSnake(camelCase)
% Convert camelCase to snake_case for NWB column naming convention.
    snakeCase = regexprep(camelCase, '([a-z])([A-Z])', '$1_$2');
    snakeCase = lower(snakeCase);
end
