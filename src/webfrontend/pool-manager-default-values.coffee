class ez5.PoolManagerDefaultValues extends ez5.PoolPlugin

  # find matching mask for linked-table by full path (e.g. "poolmanager_example_helms.poolmanager_example_helms__first_nested.link_to_ot3")
  # where last entry is the field and not part of the maskpath
  # default level = 2 (first linked-table)
  findMaskForLinkedTableByFullPath = (mask, fullPath, level = 2) ->
    # build search path for level
    pathParts = fullPath.split '.'
    
    # max level
    finalLevel = pathParts.length

    if pathParts.length < level
      return mask

    # slice pathParts to current level
    pathParts = pathParts.slice(0, level)
    # and join again
    searchPath = pathParts.join '.'

    # search for mask via FieldSchema._full_name
    nextField= mask.fields.find (f) -> f.FieldSchema?._full_name is searchPath

    if nextField.mask and level is finalLevel and fullPath is searchPath
      return nextField.mask

    # if linked-table, recursiv one level deeper
    level++
    if nextField.FieldSchema?.kind is 'linked-table' and nextField.mask?
      return findMaskForLinkedTableByFullPath(nextField.mask, fullPath, level)
    
    return null


  debugAllPathNames = (mask, level = 2) ->
    # iterate over all mask.fields and print their full path names and go recursively into linked-tables
    for field in mask.fields
      if field.FieldSchema?._full_name?
        console.log "Field full name:", field.FieldSchema._full_name
      if field.FieldSchema?.kind is 'linked-table' and field.mask?
        debugAllPathNames(field.mask, level + 1)

    return null


  findFieldSchema: (mask, fieldnameDatamodel) ->
    # loop through all masks and find the one with the name fieldnameDatamodel == __all_fields
    fieldSchema = false
    maskFields = mask
    if mask?.mask?.fields
      maskFields = mask.mask.fields
    for maskEntry in maskFields
      # it is field or linkfield --> ready
      if maskEntry.kind == 'field' || maskEntry.kind == 'link'
        if maskEntry._full_name == fieldnameDatamodel
          fieldSchema = maskEntry
          return fieldSchema
      # it is a linked-table --> recursive call
      if maskEntry.kind == 'linked-table'
        # recursive call
        fieldSchema = @findFieldSchema(maskEntry, fieldnameDatamodel)
        if fieldSchema
          return fieldSchema
      if fieldSchema
        return fieldSchema
    return fieldSchema


  getTabs: (tabs) ->
    that = @

    # get fields from baseconfig
    baseConfig = ez5.session.getBaseConfig("plugin", "default-values-from-pool")
    
    debugPaths = baseConfig['DefaultValuesFromPool']['enable_debug'] || false

    # maybe output all path names of all masks for debug
    if debugPaths
      for mask in ez5.mask.CURRENT.masks
        console.warn "Mask:", mask.name
        mask = new Mask("CURRENT", mask.mask_id)
        debugAllPathNames(mask)

    # main config for the default values
    config = baseConfig['DefaultValuesFromPool']['default_value_field_definitor'] || baseConfig['DefaultValuesFromPool']
    if config
      if typeof config is 'string'
        config = JSON.parse config
      @config = config

    if !config or !config.data_table
      return  

    # sort fields by objecttype
    groupedDataTable = config.data_table.reduce (acc, item) ->
      acc[item.objecttype] ?= []
      acc[item.objecttype].push
        label: item.label
        fieldname: item.fieldname
        fieldtype: item.fieldtype
        dantevoc: item.dantevoc
        dantemode: item.dantemode
        objecttype: item.objecttype
      acc
    , {}

    objecttypeBlocks = []

    for groupDataKey, groupDataValue of groupedDataTable
      fields = []
      for field in groupDataValue
        # build fields (only input, dante, objecttype are allowed)
        if field?.fieldname && field?.label && field?.objecttype && field?.fieldtype
          ##########################################################################################
          # input text_online
          ##########################################################################################
          if field.fieldtype == 'input'
            newField =
              type: CUI.Input
              textarea: false
              name: field.fieldname
              form:
                label: field.label
                hint: 'Fieldname: ' + field.fieldname
            fields.push newField

          ##########################################################################################
          # DANTE-field
          ##########################################################################################
          if field.fieldtype == 'dante'
            newField =
              type: CUI.DataFieldProxy
              name: 'dante'
              element: ((field) ->
                return (datafield) ->
                  data = datafield.getData()
                  dataFieldNode = datafield.getDataFields()[0]
                  dante = new CustomDataTypeDANTE
                  opts = {
                    data: data
                    name: datafield.getName()
                    callfrompoolmanager: true
                    initialcallfrompoolmanager: true
                    editorstyle: field.dantemode
                    voc: field.dantevoc
                    datafieldproxy: dataFieldNode
                  }
                  # clone opts, because of async
                  optsClone = CUI.util.copyObject(opts)
                  value = dante.renderEditorInput(data, {}, optsClone)
                  return value
              )(JSON.parse(JSON.stringify(field)))

              name: field.fieldname
              form:
                label: field.label
                hint: 'Fieldname: ' + field.fieldname
            fields.push newField

          ##########################################################################################
          # Objecttype-Link
          ##########################################################################################            
          if (field.fieldtype.startsWith ('record')) 
            do (ld = field) ->
              ld.linkedObjecttype = ld.fieldtype.replace('record|||', '')
              schemaTable = ez5.schema.CURRENT._table_by_name?[ld.objecttype]
              if ! schemaTable 
                console.warn "fylr-plugin-default-values: recordtype " + ld.linkedObjecttype + " not found in schema!"
                return

              maskFields = schemaTable._preferred_mask.fields
              fieldSchema = that.findFieldSchema(maskFields, ld.fieldname)
              if ! fieldSchema 
                console.warn "fylr-plugin-default-values: field " + ld.fieldname + " not found in schema!"
                return

              availableMasks = ez5.mask.CURRENT._masks_by_table_id[schemaTable.table_id]
              allFieldsMask = availableMasks.find((m) -> m.name.endsWith '__all_fields') ? availableMasks[0]

              maskForLinkedObject = new Mask("CURRENT", allFieldsMask.mask_id)

              # maskPathArray from datamodel
              fullPath = ld.fieldname

              # remove last field, because we are searching for the mask of the nested table
              nestedPath = fullPath.substring(0, fullPath.lastIndexOf('.'))

              # mask is per default the all_fields mask of the current objecttype
              maskForLinkedObject = new Mask("CURRENT", allFieldsMask.mask_id)

              # but if in nested, mask has to be found recursively in default mask
              if nestedPath.indexOf('.') >= 0 && nestedPath != ld.objecttype
                maskForLinkedObject = findMaskForLinkedTableByFullPath(maskForLinkedObject, nestedPath)

              unless maskForLinkedObject?
                console.warn "Could not find mask for linked-table path:", ld.fieldname
                return

              linkedObjectField = new LinkedObject(maskForLinkedObject, fieldSchema)
              # overwrite field.name, because otherwise it contains only the row-name and not the path
              linkedObjectField.name = -> fieldSchema._full_name

              newField1 =
                type: CUI.DataFieldProxy
                element: (datafield) ->
                    data = datafield.getData()                  
                    value = linkedObjectField.renderEditorInput(data, {}, {})              
                name: ld.fieldname
                form:
                  label: ld.label
                  hint: 'LinkedObjecttype: ' + ld.linkedObjecttype + '\n\r Path: ' + ld.fieldname
                  name: ld.fieldname

              fields.push newField1

      objecttypeForm = new CUI.Form
        data: @_pool.data.pool
        name: "custom_data"
        fields: fields

      objecttypeBlock = new CUI.Block
        text: groupDataKey
        content: => objecttypeForm.start()

      objecttypeBlocks.push objecttypeBlock

    tabs.push
      name: $$('defaultvaluesfrompool.pool.manager.default.values.tab.headline')
      text: $$('defaultvaluesfrompool.pool.manager.default.values.tab.headline')
      content: => new CUI.VerticalList
                    content: objecttypeBlocks
    
    return tabs

  getSaveData: (save_data) ->
    that = @
    for customFieldKey, customField of that._pool.data.pool.custom_data
      if customField
          # delete empty data and save valid data
          if typeof customField == 'object' and Object.keys(customField).length == 0
            delete save_data.pool.custom_data[customFieldKey]        
          else
            save_data.pool.custom_data[customFieldKey] = CUI.util.copyObject(customField,true)
      else
        delete save_data.pool.custom_data[customFieldKey]
    return save_data


Pool.plugins.registerPlugin(ez5.PoolManagerDefaultValues)