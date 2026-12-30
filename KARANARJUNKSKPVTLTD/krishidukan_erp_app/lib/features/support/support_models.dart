import 'package:cloud_firestore/cloud_firestore.dart';

import '../../core/brand.dart';
import '../../core/install_info.dart';
import '../../core/parse.dart';
import '../analytics/models.dart';

/// Same documents, choices and limits as the web's Support Tickets page
/// (src/types/support.ts). The platform's support team answers there.

const ticketsCollection = 'supportTickets';

const ticketCategories = [
  'Billing & Subscription',
  'Technical Issue / Bug',
  'Feature Request',
  'Account & Access',
  'Data & Reports',
  fieldSalesCategory,
  'Other',
];
const fieldSalesCategory = 'Field Sales';

const ticketPriorities = {
  'low': 'Low',
  'medium': 'Medium',
  'high': 'High',
  'urgent': 'Urgent',
};
const ticketStatuses = {
  'open': 'Open',
  'in_progress': 'In Progress',
  'resolved': 'Resolved',
  'closed': 'Closed',
};

const ticketSubjectMax = 150;
const ticketDescriptionMax = 3000;

final _letter = RegExp(r'\p{L}', unicode: true);

String? subjectProblem(String v) {
  final s = v.trim();
  return _letter.allMatches(s).length < 3 || s.length > ticketSubjectMax
      ? 'Write a subject of at least 3 letters.'
      : null;
}

String? descriptionProblem(String v) {
  final s = v.trim();
  return s.length < 10 || !_letter.hasMatch(s) || s.length > ticketDescriptionMax
      ? 'Describe the problem in at least 10 characters.'
      : null;
}

class SupportTicket {
  const SupportTicket({
    required this.id,
    required this.subject,
    required this.category,
    required this.description,
    required this.priority,
    required this.status,
    this.adminResponse = '',
    this.attachmentUrl = '',
    this.attachmentName = '',
    this.createdAt,
    this.pending = false,
  });

  factory SupportTicket.fromDoc(String id, Map<String, dynamic> d,
      {bool pending = false}) {
    final priority = str(d['priority']);
    final status = str(d['status']);
    return SupportTicket(
      id: id,
      subject: str(d['subject']),
      category: str(d['category']),
      description: str(d['description']),
      priority: ticketPriorities.containsKey(priority) ? priority : 'medium',
      status: ticketStatuses.containsKey(status) ? status : 'open',
      adminResponse: str(d['adminResponse']).trim(),
      attachmentUrl: str(d['attachmentUrl']),
      attachmentName: str(d['attachmentName']),
      createdAt: tsToDate(d['createdAt']),
      pending: pending,
    );
  }

  final String id;
  final String subject;
  final String category;
  final String description;
  final String priority;
  final String status;
  final String adminResponse;
  final String attachmentUrl;
  final String attachmentName;
  final DateTime? createdAt;

  /// Still on this phone, waiting for a connection.
  final bool pending;

  bool get finished => status == 'resolved' || status == 'closed';
}

/// Newest first; one just sent has no server time yet and comes first.
int newestFirst(SupportTicket a, SupportTicket b) {
  if (a.createdAt == null || b.createdAt == null) {
    return a.createdAt == b.createdAt ? 0 : (a.createdAt == null ? -1 : 1);
  }
  return b.createdAt!.compareTo(a.createdAt!);
}

/// The document firestore.rules accepts: the sender's own identity, always open.
Map<String, dynamic> newTicketDoc({
  required String subject,
  required String category,
  required String description,
  required String priority,
  required String tenantId,
  required String businessName,
  required String userId,
  required String userName,
  required String userEmail,
  required String userRole,
  InstallInfo? install,
}) =>
    {
      'subject': subject.trim(),
      'category': category,
      'description': description.trim(),
      'priority': priority,
      'status': 'open',
      'tenantId': tenantId,
      'businessName': businessName.isEmpty ? tenantId : businessName,
      'userId': userId,
      'userName': userName.isEmpty ? 'Member' : userName,
      'userEmail': userEmail,
      if (userRole.isNotEmpty) 'userRole': userRole,
      // The build and phone the problem was seen on, kept as they were then.
      if (install != null)
        'client': {'app': Brand.appId, ...install.toMap()},
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };
