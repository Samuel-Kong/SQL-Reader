import SwiftUI
import SQLite3

struct ContentView: View {
    @State private var databasePath: String? = nil
    @State private var tables: [String] = []
    @State private var selectedTable: String? = nil
    @State private var tableData: [[String: String]] = []
    @State private var columns: [String] = []
    @State private var query: String = ""
    @State private var showFileImporter = false
    @State private var errorMessage: String? = nil
    
    var body: some View {
        NavigationView {
            // Sidebar
            List(selection: $selectedTable) {
                Section("Tables") {
                    ForEach(tables, id: \.self) { table in
                        Text(table)
                            .contextMenu {
                                Button("Query Table") {
                                    query = "SELECT * FROM \"\(table)\""
                                    executeQuery()
                                }
                            }
                    }
                }
            }
            .frame(minWidth: 200)
            .toolbar {
                ToolbarItem {
                    Button(action: { showFileImporter = true }) {
                        Label("Open Database", systemImage: "folder")
                    }
                }
            }
            
            // Main Content
            VStack {
                // Query Editor
                HStack {
                    TextEditor(text: $query)
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 80)
                    
                    Button(action: executeQuery) {
                        Label("Run", systemImage: "play.fill")
                    }
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding()
                
                // Results Table
                if !tableData.isEmpty {
                    Table(columns: columns, rows: tableData)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack {
                        Image(systemName: "tablecells")
                            .font(.system(size: 48))
                            .foregroundColor(.secondary)
                            .padding()
                        Text("No data to display")
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                
                // Status Bar
                if let error = errorMessage {
                    Text(error)
                        .foregroundColor(.red)
                        .padding(4)
                } else if let path = databasePath {
                    Text(path)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(4)
                }
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.database],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    openDatabase(at: url)
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openDatabase)) { notification in
            if let url = notification.object as? URL {
                openDatabase(at: url)
            }
        }
    }
    
    private func openDatabase(at url: URL) {
        do {
            // Check if the file is accessible
            guard url.startAccessingSecurityScopedResource() else {
                errorMessage = "Cannot access the selected file"
                return
            }
            
            defer { url.stopAccessingSecurityScopedResource() }
            
            // Open the database
            var db: OpaquePointer?
            if sqlite3_open(url.path, &db) == SQLITE_OK {
                self.databasePath = url.path
                self.errorMessage = nil
                
                // Get all tables
                var statement: OpaquePointer?
                let query = "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'"
                
                if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
                    var tables: [String] = []
                    while sqlite3_step(statement) == SQLITE_ROW {
                        if let cString = sqlite3_column_text(statement, 0) {
                            let tableName = String(cString: cString)
                            tables.append(tableName)
                        }
                    }
                    self.tables = tables
                    
                    // Select the first table by default
                    if let firstTable = tables.first {
                        self.selectedTable = firstTable
                        self.query = "SELECT * FROM \"\(firstTable)\""
                        executeQuery()
                    }
                }
                
                sqlite3_finalize(statement)
                sqlite3_close(db)
            } else {
                errorMessage = "Failed to open database"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    
    private func executeQuery() {
        guard let dbPath = databasePath, !query.isEmpty else { return }
        
        var db: OpaquePointer?
        if sqlite3_open(dbPath, &db) == SQLITE_OK {
            var statement: OpaquePointer?
            
            if sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK {
                var rows: [[String: String]] = []
                var columns: [String] = []
                let columnCount = sqlite3_column_count(statement)
                
                // Get column names
                for i in 0..<columnCount {
                    if let name = sqlite3_column_name(statement, i) {
                        columns.append(String(cString: name))
                    }
                }
                
                // Get rows
                while sqlite3_step(statement) == SQLITE_ROW {
                    var row: [String: String] = [:]
                    for i in 0..<columnCount {
                        let columnName = String(cString: sqlite3_column_name(statement, i))
                        if let value = sqlite3_column_text(statement, i) {
                            row[columnName] = String(cString: value)
                        } else {
                            row[columnName] = "NULL"
                        }
                    }
                    rows.append(row)
                }
                
                self.columns = columns
                self.tableData = rows
                self.errorMessage = nil
            } else {
                if let error = sqlite3_errmsg(db) {
                    errorMessage = String(cString: error)
                } else {
                    errorMessage = "Invalid query"
                }
            }
            
            sqlite3_finalize(statement)
            sqlite3_close(db)
        } else {
            errorMessage = "Failed to open database"
        }
    }
}

// Table View for displaying query results
struct Table: NSViewRepresentable {
    let columns: [String]
    let rows: [[String: String]]
    
    func makeNSView(context: Context) -> NSScrollView {
        let tableView = NSTableView()
        
        // Configure table columns
        for column in columns {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column))
            tableColumn.title = column
            tableColumn.width = 150
            tableView.addTableColumn(tableColumn)
        }
        
        // Set up data source
        tableView.dataSource = context.coordinator
        
        // Configure scroll view
        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        
        return scrollView
    }
    
    func updateNSView(_ nsView: NSScrollView, context: Context) {
        if let tableView = nsView.documentView as? NSTableView {
            tableView.reloadData()
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }
    
    class Coordinator: NSObject, NSTableViewDataSource {
        let parent: Table
        
        init(_ parent: Table) {
            self.parent = parent
        }
        
        func numberOfRows(in tableView: NSTableView) -> Int {
            return parent.rows.count
        }
        
        func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
            guard let column = tableColumn else { return nil }
            let rowData = parent.rows[row]
            return rowData[column.identifier.rawValue] ?? ""
        }
    }
}

// Extension to add database file type
extension UTType {
    static let database = UTType(exportedAs: "public.database", conformingTo: .data)
}

// Preview
struct ContentView_Previews: PreviewProvider {
    static var previews: some View {
        ContentView()
    }
}
